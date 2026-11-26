import Foundation
import AppKit
import CryptoKit

/// Manifesto publicado no feed: {version, date, notes, url, sha256, minimumSystem}.
struct UpdateManifest: Decodable, Equatable {
    let version: String
    let date: String?
    let notes: [String]
    let url: String
    let sha256: String
    let minimumSystem: String?
}

/// Qual sheet do atualizador está aberto (um por vez).
enum UpdateSheetKind: String, Identifiable {
    case update, whatsNew, about
    var id: String { rawValue }
}

/// Etapas visíveis da atualização, na ordem.
enum UpdateStep: Int, CaseIterable, Identifiable {
    case checking, downloading, verifying, preparing, installing, done
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .checking: "Verificando"
        case .downloading: "Baixando"
        case .verifying: "Conferindo integridade"
        case .preparing: "Preparando"
        case .installing: "Instalando"
        case .done: "Pronto"
        }
    }
    var detail: String {
        switch self {
        case .checking: "Versão, sistema mínimo e permissão de escrita"
        case .downloading: "Pacote da nova versão"
        case .verifying: "SHA-256 do arquivo baixado"
        case .preparing: "Extração e verificação da assinatura"
        case .installing: "Troca o app e reabre"
        case .done: "O Peep Terminal vai reabrir na nova versão"
        }
    }
}

enum UpdateStepState: Equatable { case pending, active, done, failed }

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Central de versão, novidades e atualização. Sem servidor próprio: lê um manifesto JSON (https:// ou file://).
@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    private enum Key {
        static let feed = "peep.update.feedURL"
        static let lastCheck = "peep.update.lastCheck"
        static let skipped = "peep.update.skippedVersion"
        static let lastSeen = "peep.update.lastSeenVersion"
        static let backup = "peep.update.pendingBackup"
        static let backupVersion = "peep.update.pendingBackupVersion"
        static let mode = "peep.update.mode"
    }
    private static let checkInterval: TimeInterval = 1 * 3600
    /// Endereço do feed gravado no app (chave PeepUpdateFeed do Info.plist).
    static var bundledFeed: String { (Bundle.main.infoDictionary?["PeepUpdateFeed"] as? String) ?? "" }
    private static let countdownSeconds = 10

    /// O que fazer quando houver atualização.
    enum Mode: String, CaseIterable, Identifiable {
        case ask, auto
        var id: String { rawValue }
        var label: String {
            switch self {
            case .ask: "Perguntar sempre (popup)"
            case .auto: "Instalar e reabrir automaticamente"
            }
        }
    }

    /// Atualização já baixada, conferida e extraída, esperando só a troca do bundle.
    struct Prepared {
        let version: String
        let app: URL
        let target: URL
        let work: URL
    }

    // Apresentação
    @Published var presented: UpdateSheetKind?
    var showUpdate: Bool {
        get { presented == .update }
        set { setPresented(.update, newValue) }
    }
    var showWhatsNew: Bool {
        get { presented == .whatsNew }
        set { setPresented(.whatsNew, newValue) }
    }
    var showAbout: Bool {
        get { presented == .about }
        set { setPresented(.about, newValue) }
    }

    // Estado da atualização
    @Published private(set) var manifest: UpdateManifest?
    @Published private(set) var states: [UpdateStep: UpdateStepState] = [:]
    @Published private(set) var progress: Double = 0
    @Published private(set) var receivedBytes: Int64 = 0
    @Published private(set) var expectedBytes: Int64 = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var isWorking = false
    @Published private(set) var isChecking = false
    @Published private(set) var checkStatus: String?
    @Published private(set) var prepared: Prepared?
    /// Segundos até reabrir sozinho (modo automático); nil = sem contagem.
    @Published private(set) var countdown: Int?
    /// Terminais com agentes rodando que serão encerrados na troca.
    @Published private(set) var runningAgents: [String] = []
    /// A atualização em curso veio do modo automático.
    @Published private(set) var automatic = false

    @Published var mode: Mode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Key.mode) }
    }

    /// Lista de terminais com agente rodando. Padrão: lê AppState.shared; pode ser trocada na integração.
    var runningAgentsProvider: () -> [String] = {
        AppState.shared.sessions.values
            .filter { $0.running && $0.cli != .terminal }
            .map { s in
                let t = s.liveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? "\(s.cli.label) · \(s.shortID)" : "\(s.cli.label) · \(t)"
            }
            .sorted()
    }

    @Published var feedURLString: String {
        didSet { UserDefaults.standard.set(feedURLString.trimmingCharacters(in: .whitespaces), forKey: Key.feed) }
    }

    private var launched = false
    private var pendingUpdate = false
    private var periodicTimer: Timer?
    private var countdownTask: Task<Void, Never>?

    private init() {
        // Feed: o que o usuário configurou ou, na falta, o endereço embutido pelo scripts/release.sh no Info.plist.
        let saved = UserDefaults.standard.string(forKey: Key.feed) ?? ""
        // Um feed local (file://) esquecido de testes não pode esconder o feed público embutido no app.
        let staleLocal = saved.lowercased().hasPrefix("file:") && !Self.bundledFeed.isEmpty
        feedURLString = (saved.isEmpty || staleLocal) ? Self.bundledFeed : saved
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: Key.mode) ?? "") ?? .auto
        resetSteps()
        // Atualização preparada e não instalada: a pasta temporária sai junto com o app
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UpdateCenter.shared.discardPreparedOnQuit() }
        }
    }

    // MARK: Abertura

    /// Chamado uma vez na abertura: limpa a instalação anterior, mostra as Novidades e verifica em segundo plano.
    func launchCheck() {
        guard !launched else { return }
        launched = true
        cleanupPreviousInstall()

        let d = UserDefaults.standard
        if d.string(forKey: Key.lastSeen) != AppVersion.current {
            d.set(AppVersion.current, forKey: Key.lastSeen)
            if Changelog.shared.release(AppVersion.current) != nil { presented = .whatsNew }
        }

        checkIfDue()
        // Com o app aberto, confere a cada 15 min se já passaram 6 h desde a última verificação
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateCenter.shared.checkIfDue() }
        }
    }

    private func checkIfDue() {
        guard feedURL != nil, prepared == nil, !isWorking else { return }
        let last = UserDefaults.standard.double(forKey: Key.lastCheck)
        if Date().timeIntervalSince1970 - last >= Self.checkInterval {
            Task { await check(userInitiated: false) }
        }
    }

    /// Botão "Procurar atualizações".
    func checkNow() { Task { await check(userInitiated: true) } }

    /// Chamado quando um sheet fecha: mostra a atualização que chegou enquanto outro estava aberto.
    func sheetDismissed() {
        // Fechar o popup durante a contagem vale como "Adiar"
        if countdown != nil, presented != .update { cancelCountdown() }
        guard presented == nil, pendingUpdate else { return }
        pendingUpdate = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.presented == nil, self.manifest != nil else { return }
            self.presented = .update
        }
    }

    /// Versão publicada que é mais nova que a instalada (nil = em dia ou ainda não verificado).
    var availableVersion: String? {
        if let p = prepared { return p.version }
        if let m = manifest, AppVersion.isNewer(m.version) { return m.version }
        return nil
    }

    func openAbout() { presented = .about }
    func openRoadmap() { presented = .about }

    // MARK: Feed

    var feedURL: URL? { Self.parseFeed(feedURLString) }

    /// Só https:// (com host) ou file:// (build local do desenvolvedor).
    static func parseFeed(_ text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let url = URL(string: s), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "https", url.host?.isEmpty == false { return url }
        if scheme == "file", !url.path.isEmpty { return url }
        return nil
    }

    var feedIsValid: Bool { feedURLString.trimmingCharacters(in: .whitespaces).isEmpty || feedURL != nil }

    private func check(userInitiated: Bool) async {
        guard !isChecking, !isWorking else { return }
        if let p = prepared {
            // Já baixada e conferida: só falta reabrir
            if userInitiated { checkStatus = "A versão \(p.version) está pronta para instalar."; presented = .update }
            return
        }
        guard let feed = feedURL else {
            if userInitiated {
                checkStatus = feedURLString.isEmpty
                    ? "Configure o endereço do feed de atualizações abaixo."
                    : "Endereço do feed inválido: use https:// ou file://."
            }
            return
        }
        isChecking = true
        if userInitiated { checkStatus = "Procurando atualizações…" }
        defer { isChecking = false }
        do {
            let m = try await Self.fetchManifest(feed)
            try Self.validate(m, feed: feed)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Key.lastCheck)
            guard AppVersion.isNewer(m.version) else {
                checkStatus = "Você já está na versão mais recente (v\(AppVersion.current))."
                if userInitiated { AppState.shared.flash("Você já está na versão mais recente (v\(AppVersion.current))") }
                return
            }
            if !userInitiated, UserDefaults.standard.string(forKey: Key.skipped) == m.version { return }
            manifest = m
            errorMessage = nil
            resetSteps()
            states[.checking] = .done
            checkStatus = "Nova versão disponível: v\(m.version)."
            if mode == .auto && !userInitiated {
                // Automático: baixa, confere e prepara em segundo plano; o popup aparece antes de reabrir
                beginUpdate(m, automatic: true)
            } else {
                present()
            }
        } catch {
            if userInitiated {
                checkStatus = error.localizedDescription
                AppState.shared.flash("Não deu para procurar atualizações: \(error.localizedDescription)")
            }
        }
    }

    static func fetchManifest(_ feed: URL) async throws -> UpdateManifest {
        let data: Data
        if feed.isFileURL {
            guard let d = try? Data(contentsOf: feed) else { throw UpdateError("Não encontrei o manifesto em \(feed.path).") }
            data = d
        } else {
            let req = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
            let (d, resp): (Data, URLResponse)
            do { (d, resp) = try await URLSession(configuration: .ephemeral).data(for: req) }
            catch { throw UpdateError("Sem conexão com o feed de atualizações: \(error.localizedDescription)") }
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                throw UpdateError("O feed de atualizações respondeu com erro (\((resp as? HTTPURLResponse)?.statusCode ?? 0)).")
            }
            data = d
        }
        guard data.count < 1_000_000 else { throw UpdateError("O manifesto de atualização é grande demais.") }
        do { return try JSONDecoder().decode(UpdateManifest.self, from: data) }
        catch { throw UpdateError("O manifesto de atualização é inválido.") }
    }

    /// Confere versão, hash, esquema do pacote e sistema mínimo.
    static func validate(_ m: UpdateManifest, feed: URL?) throws {
        guard SemVer(m.version) != nil else { throw UpdateError("Versão inválida no manifesto: \(m.version).") }
        let hex = m.sha256.lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            throw UpdateError("O manifesto não traz um SHA-256 válido.")
        }
        guard let url = URL(string: m.url), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "file" else {
            throw UpdateError("O pacote precisa estar em https:// ou file://.")
        }
        // Feed na internet não pode apontar para arquivo local
        if feed?.isFileURL == false, scheme != "https" { throw UpdateError("Um feed https:// só pode apontar para pacotes https://.") }
        if let min = m.minimumSystem, !min.isEmpty {
            let p = min.split(separator: ".").compactMap { Int($0) }
            let v = OperatingSystemVersion(majorVersion: p.first ?? 0, minorVersion: p.count > 1 ? p[1] : 0,
                                           patchVersion: p.count > 2 ? p[2] : 0)
            if !ProcessInfo.processInfo.isOperatingSystemAtLeast(v) {
                throw UpdateError("A versão \(m.version) exige macOS \(min) ou mais novo.")
            }
        }
    }

    // MARK: Ações do popup

    func later() { presented = nil }

    func skipVersion() {
        if let v = manifest?.version { UserDefaults.standard.set(v, forKey: Key.skipped) }
        presented = nil
    }

    /// Aviso mostrado antes de começar (ex.: sem permissão de escrita).
    var installWarning: String? {
        do { _ = try Self.installTarget(); return nil } catch { return error.localizedDescription }
    }

    /// Botão "Atualizar agora".
    func startUpdate() {
        guard let m = manifest else { return }
        beginUpdate(m, automatic: false)
    }

    private func beginUpdate(_ m: UpdateManifest, automatic: Bool) {
        guard !isWorking, prepared == nil else { return }
        isWorking = true
        self.automatic = automatic
        errorMessage = nil
        resetSteps()
        Task { await runUpdate(m) }
    }

    /// Abre o popup de atualização agora ou, se outro sheet estiver aberto, quando ele fechar.
    private func present() {
        if presented == nil || presented == .about { presented = .update } else if presented != .update { pendingUpdate = true }
    }

    /// Etapas 1 a 4: tudo que pode falhar acontece antes de tocar no app instalado.
    private func runUpdate(_ m: UpdateManifest) async {
        var step = UpdateStep.checking
        var work: URL?
        do {
            // 1. Verificando
            states[.checking] = .active
            let target = try Self.installTarget()
            try Self.validate(m, feed: feedURL)
            guard AppVersion.isNewer(m.version) else { throw UpdateError("A versão \(m.version) não é mais nova que a atual.") }
            guard let source = URL(string: m.url) else { throw UpdateError("Endereço do pacote inválido.") }
            let dir = try Self.makeWorkDir()
            work = dir
            states[.checking] = .done

            // 2. Baixando
            step = .downloading; states[step] = .active
            let zip = dir.appendingPathComponent("update.zip")
            try await download(source, to: zip)
            states[step] = .done

            // 3. Conferindo integridade
            step = .verifying; states[step] = .active
            let hash = try await Task.detached { try Self.sha256(of: zip) }.value
            guard hash == m.sha256.lowercased() else {
                throw UpdateError("O arquivo baixado não confere (SHA-256 diferente). Nada foi instalado.")
            }
            states[step] = .done

            // 4. Preparando
            step = .preparing; states[step] = .active
            let bundleID = Bundle.main.bundleIdentifier
            let app = try await Task.detached { try Self.prepare(zip: zip, work: dir, version: m.version, bundleID: bundleID) }.value
            try? FileManager.default.removeItem(at: zip)   // o zip já foi extraído e conferido
            states[step] = .done

            prepared = Prepared(version: m.version, app: app, target: target, work: dir)
            isWorking = false
            readyToRestart()
        } catch {
            states[step] = .failed
            errorMessage = error.localizedDescription
            isWorking = false
            if automatic { checkStatus = "A atualização automática falhou: \(error.localizedDescription)" }
            if let work { Self.removeWorkDir(work) }
        }
    }

    /// Pronto para trocar o bundle: decide entre instalar já, contar 10 s ou pedir confirmação.
    private func readyToRestart() {
        runningAgents = runningAgentsProvider()
        if !runningAgents.isEmpty || automatic {
            // Agentes rodando: sempre pede confirmação. Automático sem agentes: contagem no popup.
            present()
            if presented == .update { startCountdownIfNeeded() }
        } else {
            installNow()
        }
    }

    /// Chamado quando o popup aparece (inicia a contagem do modo automático, se for o caso).
    func sheetAppeared() { startCountdownIfNeeded() }

    private func startCountdownIfNeeded() {
        guard prepared != nil, automatic, countdown == nil, countdownTask == nil, !isInstalling else { return }
        runningAgents = runningAgentsProvider()
        guard runningAgents.isEmpty else { return }
        countdown = Self.countdownSeconds
        countdownTask = Task { [weak self] in
            while let self, let c = self.countdown, c > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, self.countdown != nil else { return }
                self.countdown = c - 1
            }
            guard let self, !Task.isCancelled, self.countdown == 0 else { return }
            self.countdownTask = nil
            self.countdown = nil
            // Um agente pode ter começado durante a contagem: aí pede confirmação
            self.runningAgents = self.runningAgentsProvider()
            if self.runningAgents.isEmpty { self.installNow() }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel(); countdownTask = nil
        countdown = nil
    }

    /// Botão "Adiar": a versão preparada fica guardada até reabrir pelo popup ou o app fechar.
    func postpone() {
        cancelCountdown()
        automatic = false
        presented = nil
        if let p = prepared { checkStatus = "A versão \(p.version) está pronta. Abra o popup para reabrir e instalar." }
    }

    /// Reabre o popup de uma versão já preparada.
    func reviewPrepared() {
        runningAgents = runningAgentsProvider()
        presented = .update
    }

    @Published private(set) var isInstalling = false

    /// Etapas 5 e 6: inicia o instalador, que espera o app sair, e encerra o app.
    func installNow() {
        guard let p = prepared, !isInstalling else { return }
        cancelCountdown()
        isInstalling = true
        states[.installing] = .active
        do {
            let backupDir = p.work.appendingPathComponent("antigo")
            try Self.launchInstaller(newApp: p.app, target: p.target, backupDir: backupDir, work: p.work)
            let d = UserDefaults.standard
            d.set(backupDir.appendingPathComponent(p.target.lastPathComponent).path, forKey: Key.backup)
            d.set(p.version, forKey: Key.backupVersion)
            states[.installing] = .done
            states[.done] = .done
            // Com um sheet aberto o SwiftUI recusa o encerramento (visto no teste: "Cancelado pelo usuário").
            // Fecha o popup, pede para sair e, se ainda estiver aberto em 3 s, salva e sai direto:
            // o instalador só troca o bundle depois que este processo some.
            Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                presented = nil
                try? await Task.sleep(nanoseconds: 600_000_000)
                NSApp.terminate(nil)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                AppState.shared.saveNow()
                AppState.shared.stopServers()
                exit(0)
            }
        } catch {
            states[.installing] = .failed
            errorMessage = error.localizedDescription
            isInstalling = false
        }
    }

    /// Ao sair sem instalar, apaga a versão preparada (fica só na pasta temporária nossa).
    fileprivate func discardPreparedOnQuit() {
        guard let p = prepared, !isInstalling else { return }
        Self.removeWorkDir(p.work)
        prepared = nil
    }

    private func resetSteps() {
        states = Dictionary(uniqueKeysWithValues: UpdateStep.allCases.map { ($0, UpdateStepState.pending) })
        progress = 0; receivedBytes = 0; expectedBytes = 0
    }

    private func setPresented(_ kind: UpdateSheetKind, _ on: Bool) {
        if on { presented = kind } else if presented == kind { presented = nil }
    }

    // MARK: Download

    private func download(_ source: URL, to dest: URL) async throws {
        if source.isFileURL {
            let fm = FileManager.default
            guard fm.fileExists(atPath: source.path) else { throw UpdateError("Pacote não encontrado em \(source.path).") }
            try fm.copyItem(at: source, to: dest)
            let size = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
            receivedBytes = size; expectedBytes = size; progress = 1
            return
        }
        let loader = UpdateDownloader(dest: dest) { [weak self] got, total in
            DispatchQueue.main.async {
                guard let self else { return }
                self.receivedBytes = got
                self.expectedBytes = max(total, 0)
                self.progress = total > 0 ? min(1, Double(got) / Double(total)) : 0
            }
        }
        do { try await loader.start(source) }
        catch let e as UpdateError { throw e }
        catch { throw UpdateError("Falha no download: \(error.localizedDescription)") }
        progress = 1
    }

    // MARK: Integridade e preparo (fora do main thread)

    nonisolated static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Extrai com ditto, exige um único .app com o mesmo bundle id e a versão anunciada, e confere a assinatura.
    nonisolated static func prepare(zip: URL, work: URL, version: String, bundleID: String?) throws -> URL {
        let fm = FileManager.default
        let out = work.appendingPathComponent("novo")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let (st, log) = try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path])
        guard st == 0 else { throw UpdateError("Não consegui extrair o pacote: \(log.trimmingCharacters(in: .whitespacesAndNewlines))") }

        let apps = (try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: [.isSymbolicLinkKey]))
            .filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first else { throw UpdateError("O pacote deveria conter exatamente um .app.") }
        let vals = try app.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard vals.isDirectory == true, vals.isSymbolicLink != true else { throw UpdateError("O .app do pacote é inválido.") }

        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else {
            throw UpdateError("O .app do pacote não tem Info.plist.")
        }
        if let bundleID, info["CFBundleIdentifier"] as? String != bundleID {
            throw UpdateError("O pacote é de outro app (\(info["CFBundleIdentifier"] as? String ?? "?")).")
        }
        let v = info["CFBundleShortVersionString"] as? String ?? ""
        guard AppVersion.compare(v, version) == .orderedSame else {
            throw UpdateError("O pacote traz a versão \(v), não a \(version) anunciada.")
        }
        guard let exe = info["CFBundleExecutable"] as? String,
              fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/\(exe)").path) else {
            throw UpdateError("O .app do pacote está incompleto.")
        }

        let (cs, csLog) = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard cs == 0 else {
            throw UpdateError("Assinatura inválida no app baixado: \(csLog.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return app
    }

    // MARK: Instalação

    /// Caminho do app atual, se der para trocá-lo daqui.
    nonisolated static func installTarget() throws -> URL {
        let url = URL(fileURLWithPath: Bundle.main.bundlePath).standardizedFileURL.resolvingSymlinksInPath()
        guard url.pathExtension == "app", url.pathComponents.count >= 3 else {
            throw UpdateError("O Peep Terminal não está rodando de um .app (\(url.path)). Gere o app com scripts/build-app.sh.")
        }
        if url.path.contains("/AppTranslocation/") {
            throw UpdateError("O macOS abriu o app de um local temporário. Mova o Peep Terminal para a pasta Aplicativos, abra de novo e tente outra vez.")
        }
        if (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            throw UpdateError("O app está num volume só de leitura (por exemplo, a imagem de disco). Copie-o para Aplicativos antes de atualizar.")
        }
        let parent = url.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: parent.path), fm.isWritableFile(atPath: url.path) else {
            throw UpdateError("Sem permissão de escrita em \(parent.path). Mova o app para uma pasta sua (como ~/Applications) ou instale a nova versão manualmente.")
        }
        return url
    }

    nonisolated static func makeWorkDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("peep-update-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return dir
    }

    /// Só apaga pastas criadas por nós: dentro do temporário e com o prefixo peep-update-.
    nonisolated static func isOurWorkDir(_ url: URL) -> Bool {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.resolvingSymlinksInPath().path
        let u = url.standardizedFileURL.resolvingSymlinksInPath()
        return u.deletingLastPathComponent().path == tmp && u.lastPathComponent.hasPrefix("peep-update-")
    }

    nonisolated static func removeWorkDir(_ url: URL) {
        guard isOurWorkDir(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Script temporário: espera este processo sair, guarda o app antigo, copia o novo no mesmo caminho e reabre.
    nonisolated static func launchInstaller(newApp: URL, target: URL, backupDir: URL, work: URL) throws {
        let script = work.appendingPathComponent("instalar.sh")
        try installerScript.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let logURL = work.appendingPathComponent("instalar.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), target.path, newApp.path, backupDir.path]
        if let log = FileHandle(forWritingAtPath: logURL.path) { p.standardOutput = log; p.standardError = log }
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw UpdateError("Não consegui iniciar o instalador: \(error.localizedDescription)") }
    }

    nonisolated private static let installerScript = """
    #!/bin/bash
    # Instalador temporário do Peep Terminal: espera o app sair, troca o bundle e reabre.
    set -u
    PID="$1"; TARGET="$2"; NEW="$3"; BACKUP_DIR="$4"
    log() { echo "$(date '+%H:%M:%S') $*"; }

    # Espera o app atual encerrar (até ~10 min); se não encerrar, não mexe em nada
    i=0
    while kill -0 "$PID" 2>/dev/null; do
      i=$((i+1)); [ "$i" -gt 2000 ] && { log "o app não encerrou; nada foi alterado"; exit 1; }
      sleep 0.3
    done

    # Confere os caminhos antes de mexer em qualquer coisa
    case "$TARGET" in /*/*.app) ;; *) log "destino inválido: $TARGET"; exit 1;; esac
    case "$NEW" in /*/*.app) ;; *) log "origem inválida: $NEW"; exit 1;; esac
    if [ ! -d "$TARGET" ] || [ -L "$TARGET" ]; then log "destino não é a pasta do app"; exit 1; fi
    if [ ! -d "$NEW/Contents/MacOS" ]; then log "novo app incompleto"; exit 1; fi
    mkdir -p "$BACKUP_DIR" || exit 1
    BACKUP="$BACKUP_DIR/$(basename "$TARGET")"
    if [ -e "$BACKUP" ]; then log "já existe um backup em $BACKUP"; exit 1; fi

    # Guarda o antigo (o app novo manda para a Lixeira na próxima abertura) e põe o novo no lugar
    mv "$TARGET" "$BACKUP" || { log "não consegui mover o app antigo"; exit 1; }
    if ditto "$NEW" "$TARGET"; then
      log "instalado em $TARGET"
      open "$TARGET"
    else
      log "falha ao copiar o novo app; restaurando o antigo"
      [ -e "$TARGET" ] && mv "$TARGET" "$BACKUP_DIR/falhou-$(date +%s).app"
      mv "$BACKUP" "$TARGET" && open "$TARGET"
      exit 1
    fi
    """

    /// Na abertura seguinte: se a troca deu certo, manda o app antigo para a Lixeira e apaga a pasta temporária.
    private func cleanupPreviousInstall() {
        let d = UserDefaults.standard
        guard let path = d.string(forKey: Key.backup) else { return }
        let expected = d.string(forKey: Key.backupVersion) ?? ""
        let backup = URL(fileURLWithPath: path)
        let work = backup.deletingLastPathComponent().deletingLastPathComponent()
        guard backup.pathExtension == "app", Self.isOurWorkDir(work) else {
            d.removeObject(forKey: Key.backup); d.removeObject(forKey: Key.backupVersion); return
        }
        // Ainda na versão antiga (a troca falhou): mantém o backup e tenta de novo depois
        guard AppVersion.compare(AppVersion.current, expected) == .orderedSame else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: backup.path) { try? fm.trashItem(at: backup, resultingItemURL: nil) }
        if !fm.fileExists(atPath: backup.path) { Self.removeWorkDir(work) }
        d.removeObject(forKey: Key.backup); d.removeObject(forKey: Key.backupVersion)
    }

    // MARK: Utilitário

    nonisolated static func run(_ tool: String, _ args: [String]) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// Download com progresso, só https, com teto de tamanho.
final class UpdateDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let dest: URL
    private let onProgress: (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var finishError: Error?
    private static let maxBytes: Int64 = 1_000_000_000

    init(dest: URL, onProgress: @escaping (Int64, Int64) -> Void) {
        self.dest = dest; self.onProgress = onProgress
    }

    func start(_ url: URL) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 30 * 60
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Redirecionamento só para https
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > Self.maxBytes {
            finishError = UpdateError("O pacote passou do tamanho máximo permitido.")
            downloadTask.cancel(); return
        }
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200 else {
            finishError = UpdateError("O servidor respondeu com erro (\((downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0)).")
            return
        }
        do { try FileManager.default.moveItem(at: location, to: dest) } catch { finishError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation; continuation = nil
        if let e = finishError ?? error { c?.resume(throwing: e) } else { c?.resume() }
    }
}
