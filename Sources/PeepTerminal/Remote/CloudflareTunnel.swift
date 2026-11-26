import Foundation
import AppKit
import Combine
import Darwin

/// "Acessar de qualquer rede": publica o servidor remoto local por um túnel Cloudflare.
/// Nunca liga sozinho: só por ação do usuário, e só com senha de acesso definida.
@MainActor
final class CloudflareTunnel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case quick, named
        var id: String { rawValue }
        var label: String { self == .quick ? "Link aleatório" : "Domínio próprio" }
    }

    enum Status: Equatable {
        case off, connecting, connected(String), failed(String)
    }

    @Published private(set) var status: Status = .off
    @Published var mode: Mode { didSet { d.set(mode.rawValue, forKey: Self.kMode) } }
    @Published var hostname: String { didSet { d.set(hostname, forKey: Self.kHost) } }
    @Published private(set) var binary: String?

    private let d = UserDefaults.standard
    private static let kMode = "remote.tunnel.mode"
    private static let kHost = "remote.tunnel.hostname"
    private static let kPID = "remote.tunnel.pid"
    static let tokenAccount = "remote.tunnel.token"

    private var process: Process?
    private var buffer = ""
    private var lastError = ""
    private var termObserver: NSObjectProtocol?

    init() {
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: Self.kMode) ?? "") ?? .quick
        hostname = UserDefaults.standard.string(forKey: Self.kHost) ?? ""
        binary = Self.findBinary()
        Self.killOrphan()
        // Saída do app: encerra o processo de forma síncrona (sem órfão)
        termObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopNow() }
            }
    }

    var publicURL: String? { if case .connected(let u) = status { return u }; return nil }
    var isActive: Bool { process != nil }
    var hasToken: Bool { !(Keychain.get(account: Self.tokenAccount) ?? "").isEmpty }

    func saveToken(_ t: String) { Keychain.set(t.trimmingCharacters(in: .whitespacesAndNewlines), account: Self.tokenAccount) }
    func refreshBinary() { binary = Self.findBinary() }

    /// Procura o cloudflared nos lugares do Homebrew e no PATH.
    static func findBinary() -> String? {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in dirs {
            let p = (dir as NSString).appendingPathComponent("cloudflared")
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    // MARK: Ligar / desligar

    func start(port: Int) {
        guard process == nil else { return }
        // Regra de segurança: túnel público exige a 2ª camada
        guard RemoteAuth.shared.hasPassword else {
            status = .failed("Defina uma senha de acesso antes de ligar o túnel."); return
        }
        refreshBinary()
        guard let bin = binary else { status = .failed("cloudflared não encontrado. Instale com: brew install cloudflared"); return }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        var env = ProcessInfo.processInfo.environment
        switch mode {
        case .quick:
            p.arguments = ["tunnel", "--no-autoupdate", "--url", "http://127.0.0.1:\(port)"]
        case .named:
            let host = hostname.trimmingCharacters(in: .whitespaces)
            guard !host.isEmpty else { status = .failed("Informe o hostname do túnel."); return }
            guard let token = Keychain.get(account: Self.tokenAccount), !token.isEmpty else {
                status = .failed("Cole o token do túnel nomeado."); return
            }
            // Token via variável de ambiente (equivale a --token, mas não aparece no `ps`)
            env["TUNNEL_TOKEN"] = token
            p.arguments = ["tunnel", "--no-autoupdate", "run"]
        }
        p.environment = env

        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.consume(s) }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            Task { @MainActor in self?.ended(proc, code: code) }
        }
        buffer = ""; lastError = ""
        status = .connecting
        do {
            try p.run()
            process = p
            d.set(Int(p.processIdentifier), forKey: Self.kPID)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            status = .failed("Não consegui iniciar o cloudflared: \(error.localizedDescription)")
        }
    }

    /// Desliga: SIGTERM e, se não sair em 2 s, SIGKILL.
    func stop() {
        guard let p = process else { status = .off; return }
        process = nil
        status = .off
        let pid = p.processIdentifier
        if p.isRunning { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if p.isRunning { kill(pid, SIGKILL) }
        }
        d.removeObject(forKey: Self.kPID)
    }

    /// Versão síncrona para a saída do app (o asyncAfter não chegaria a rodar).
    func stopNow() {
        guard let p = process else { return }
        process = nil
        if p.isRunning {
            p.terminate()
            let limit = Date().addingTimeInterval(1.5)
            while p.isRunning, Date() < limit { usleep(50_000) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        d.removeObject(forKey: Self.kPID)
        status = .off
    }

    // MARK: Saída do cloudflared

    private func consume(_ chunk: String) {
        buffer += chunk
        if buffer.count > 20_000 { buffer = String(buffer.suffix(8_000)) }
        for line in chunk.split(separator: "\n") where line.contains("ERR") {
            lastError = String(line.suffix(220))
        }
        guard status == .connecting else { return }
        switch mode {
        case .quick:
            if let r = buffer.range(of: #"https://[a-z0-9-]+\.trycloudflare\.com"#, options: .regularExpression) {
                status = .connected(String(buffer[r]))
            }
        case .named:
            if buffer.contains("Registered tunnel connection") {
                let host = hostname.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "https://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                status = .connected("https://\(host)")
            }
        }
    }

    private func ended(_ proc: Process, code: Int32) {
        // Ignora o fim de um processo que nós mesmos desligamos
        guard process === proc else { return }
        process = nil
        d.removeObject(forKey: Self.kPID)
        let why = lastError.isEmpty ? "cloudflared saiu (código \(code))." : lastError
        status = .failed(why)
    }

    /// Mata um cloudflared deixado por uma execução anterior que caiu (confere o nome do binário).
    private static func killOrphan() {
        let pid = pid_t(UserDefaults.standard.integer(forKey: kPID))
        UserDefaults.standard.removeObject(forKey: kPID)
        guard pid > 1 else { return }
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return }
        guard String(cString: buf).hasSuffix("/cloudflared") else { return }
        // Só se for órfão de fato (adotado pelo launchd), para não matar um cloudflared do usuário
        var info = proc_bsdinfo()
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if n == Int32(MemoryLayout<proc_bsdinfo>.size), info.pbi_ppid == 1 { kill(pid, SIGTERM) }
    }
}
