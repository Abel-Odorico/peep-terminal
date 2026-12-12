import SwiftUI
import AppKit
import PeepCore

@MainActor
final class AppState: ObservableObject {
    @Published var workspaces: [Workspace] = []
    @Published var selectedWorkspaceID: UUID = UUID()
    @Published var zoomedTabID: UUID? = nil           // modo Zoom & Foco
    @Published var snippets: [Snippet] = []
    @Published var bookmarks: [Bookmark] = []
    @Published var showAIChat = false
    @Published var showImageStudio = false
    @Published var showSidebar = true
    @Published var statusMessage: String? = nil
    @Published var renaming: RenameTarget? = nil
    @Published var showOffice = false             // Peep Office: visão dos agentes (só observa)
    @Published var planDraft: PlanDraft? = nil
    @Published var showNewTerminal = false        // diálogo "Novo terminal"
    @Published var showTmuxCenter = false         // painel de sessões (tmux)
    @Published var browserRoot: String? = nil     // raiz do navegador de pastas (nil = pasta da aba)

    let settings = AppSettings()
    var sessions: [UUID: TerminalSession] = [:]
    var webSessions: [UUID: WebSession] = [:]
    var missions: [String: Mission] = [:]
    let taskBoard = TaskBoard()
    private var server: PeepServer?
    private var saveTask: Task<Void, Never>?
    lazy var voice = VoiceRecorder(state: self)
    lazy var remote = RemoteServer(state: self)
    /// Sem isto o App Nap congela timers e a leitura dos PTYs com o app em segundo plano,
    /// e agentes "param" por minutos (visto no teste do P0). O Mac ainda pode dormir.
    private let noAppNap = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Agentes rodando nos terminais")

    // MARK: Início
    init() {
        load()
        if workspaces.isEmpty {
            var ws = Workspace(name: "Principal")
            ws.tabs = [TabModel(title: "Terminal 1")]
            ws.selectedTab = ws.tabs[0].id
            workspaces = [ws]
            selectedWorkspaceID = ws.id
        }
        NotificationCenter.default.addObserver(forName: .peepOpenURL, object: nil, queue: .main) { [weak self] note in
            let urlString = (note.object as? URL)?.absoluteString
            Task { @MainActor in
                guard let self, let urlString, let url = URL(string: urlString) else { return }
                if !LinkOpener.open(url, target: self.settings.linkTarget) { self.openWeb(urlString) }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.selectTabForClick(event)
            return event
        }
        startPeepServer()
        AlertCenter.shared.attach(to: self)
        if settings.remoteEnabled { remote.start() }
        ImageSender.installPasteMonitor(self)
        // Pacote de snippets do tmux: entra uma única vez na biblioteca de quem já tinha snippets.
        if !UserDefaults.standard.bool(forKey: "peep.snippets.tmuxPack.v1") {
            snippets.append(contentsOf: SnippetLibraryView.tmuxPack.filter { p in !snippets.contains { $0.title == p.title } })
            UserDefaults.standard.set(true, forKey: "peep.snippets.tmuxPack.v1")
            scheduleSave()
        }
    }

    // MARK: Seleção
    var workspaceIndex: Int { workspaces.firstIndex { $0.id == selectedWorkspaceID } ?? 0 }
    var currentWorkspace: Workspace { workspaces[workspaceIndex] }

    func mutateCurrent(_ body: (inout Workspace) -> Void) {
        var ws = workspaces[workspaceIndex]
        body(&ws)
        workspaces[workspaceIndex] = ws
        scheduleSave()
    }

    func mutateWorkspace(_ id: UUID, _ body: (inout Workspace) -> Void) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        var ws = workspaces[i]
        body(&ws)
        workspaces[i] = ws
        scheduleSave()
    }

    func tab(_ id: UUID) -> TabModel? {
        for ws in workspaces { if let t = ws.tabs.first(where: { $0.id == id }) { return t } }
        return nil
    }

    func workspaceID(of tabID: UUID) -> UUID? {
        workspaces.first { $0.tabs.contains { $0.id == tabID } }?.id
    }

    private func selectTabForClick(_ event: NSEvent) {
        guard let content = event.window?.contentView else { return }
        var v: NSView? = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let cur = v {
            if let pair = sessions.first(where: { $0.value.view === cur }) {
                if let wsID = workspaceID(of: pair.key), currentWorkspace.selectedTab != pair.key {
                    mutateWorkspace(wsID) { $0.selectedTab = pair.key }
                }
                return
            }
            v = cur.superview
        }
    }

    // MARK: Workspaces
    func newWorkspace(named name: String? = nil) {
        var ws = Workspace(name: name ?? "Workspace \(workspaces.count + 1)")
        let t = TabModel(title: "Terminal 1")
        ws.tabs = [t]; ws.selectedTab = t.id
        workspaces.append(ws)
        selectedWorkspaceID = ws.id
        scheduleSave()
    }

    func closeWorkspace(_ id: UUID) {
        guard workspaces.count > 1, let ws = workspaces.first(where: { $0.id == id }) else { return }
        for t in ws.tabs { dropSession(t.id) }
        workspaces.removeAll { $0.id == id }
        if selectedWorkspaceID == id { selectedWorkspaceID = workspaces[0].id }
        scheduleSave()
    }

    func renameWorkspace(_ id: UUID, to name: String) { mutateWorkspace(id) { $0.name = name } }

    // MARK: Abas
    @discardableResult
    func newTab(cli: LaunchCLI = .terminal, title: String? = nil, cwd: String? = nil,
                in wsID: UUID? = nil, persistent: Bool? = nil) -> TabModel {
        let target = wsID ?? selectedWorkspaceID
        var tab = TabModel(title: title ?? "\(cli.label) \(currentCount(target) + 1)")
        tab.cli = cli
        if let cwd { tab.cwd = cwd; settings.addRecentFolder(cwd) }
        tab.persistent = persistent
        mutateWorkspace(target) { ws in
            ws.tabs.append(tab)
            ws.selectedTab = tab.id
            if ws.mode == .canvas { Self.addNode(for: tab, to: &ws) }
        }
        return tab
    }

    /// Atalho rápido: abre a CLI numa sessão tmux (sobrevive se o app fechar), na pasta da aba atual.
    @discardableResult
    func quickLaunch(_ cli: LaunchCLI) -> TabModel? {
        guard Tmux.isInstalled else { flash("O tmux não está instalado. Instale em Configurações."); return nil }
        var cwd: String?
        if let sel = currentWorkspace.selectedTab, let t = tab(sel), t.kind == .terminal { cwd = t.cwd }
        let t = newTab(cli: cli, title: "\(cli.label) · tmux", cwd: cwd, persistent: true)
        flash("\(cli.label) aberto em sessão tmux")
        return t
    }

    private func currentCount(_ wsID: UUID) -> Int {
        workspaces.first { $0.id == wsID }?.tabs.count ?? 0
    }

    func openWeb(_ urlString: String, script: String = "") {
        var tab = TabModel(title: URL(string: urlString)?.host ?? "Web")
        tab.kind = .web; tab.url = urlString; tab.script = script
        mutateCurrent { ws in
            ws.tabs.append(tab); ws.selectedTab = tab.id
            if ws.mode == .canvas { Self.addNode(for: tab, to: &ws) }
        }
    }

    func closeTab(_ id: UUID) {
        guard let wsID = workspaceID(of: id) else { return }
        dropSession(id)
        mutateWorkspace(wsID) { ws in
            ws.tabs.removeAll { $0.id == id }
            let removed = Set(ws.nodes.filter { $0.tabID == id }.map(\.id))
            ws.nodes.removeAll { $0.tabID == id }
            ws.cables.removeAll { removed.contains($0.from) || removed.contains($0.to) }
            if ws.selectedTab == id { ws.selectedTab = ws.tabs.last?.id }
            if ws.tabs.isEmpty {
                let t = TabModel(title: "Terminal 1")
                ws.tabs = [t]; ws.selectedTab = t.id
            }
        }
        if zoomedTabID == id { zoomedTabID = nil }
    }

    func duplicateTab(_ id: UUID) {
        guard let t = tab(id), let wsID = workspaceID(of: id) else { return }
        var copy = t; copy.id = UUID(); copy.title = t.title + " (cópia)"; copy.pinned = false
        copy.teamNoteID = nil; copy.teamLeader = nil   // a cópia não entra no time nem vira segundo líder
        mutateWorkspace(wsID) { ws in
            ws.tabs.append(copy); ws.selectedTab = copy.id
            if ws.mode == .canvas { Self.addNode(for: copy, to: &ws) }
        }
    }

    func updateTab(_ id: UUID, _ body: (inout TabModel) -> Void) {
        guard let wsID = workspaceID(of: id) else { return }
        mutateWorkspace(wsID) { ws in
            if let i = ws.tabs.firstIndex(where: { $0.id == id }) { body(&ws.tabs[i]) }
        }
    }

    func togglePin(_ id: UUID) {
        updateTab(id) { $0.pinned.toggle() }
        mutateCurrent { ws in ws.tabs.sort { ($0.pinned ? 0 : 1) < ($1.pinned ? 0 : 1) } }
    }

    // MARK: Sessões de terminal
    func session(for tab: TabModel) -> TerminalSession {
        if let s = sessions[tab.id] { return s }
        let s = TerminalSession(tab: tab, settings: settings)
        sessions[tab.id] = s
        s.start()
        return s
    }

    func webSession(for tab: TabModel) -> WebSession {
        if let w = webSessions[tab.id] { return w }
        let w = WebSession(tab: tab)
        webSessions[tab.id] = w
        return w
    }

    private func dropSession(_ id: UUID) {
        if let s = sessions[id] { s.terminate() } else if Tmux.isInstalled { Tmux.kill(name: Tmux.sessionName(for: id)) }
        sessions[id] = nil
        webSessions[id] = nil
        SessionTokens.forget(id)
    }

    /// Ao sair do app: encerra só o cliente de cada terminal; as sessões tmux ficam vivas para reanexar na próxima abertura.
    func detachAllSessions() {
        for s in sessions.values { s.terminate(killTmux: false) }
    }

    // MARK: Sessões (tmux)
    /// Seleciona a aba (e o workspace dela).
    func goTo(_ tabID: UUID) {
        guard let wsID = workspaceID(of: tabID) else { return }
        selectedWorkspaceID = wsID
        mutateWorkspace(wsID) { $0.selectedTab = tabID }
        zoomedTabID = nil
    }

    /// Encerra o processo da aba (e a sessão tmux) e começa um terminal novo na mesma aba.
    func restartTerminal(_ id: UUID) {
        if let s = sessions[id] { s.terminate(killTmux: false) }
        if Tmux.isInstalled { Tmux.killNow(name: Tmux.sessionName(for: id)) }
        sessions[id] = nil
        objectWillChange.send()
        flash("Terminal reiniciado")
    }

    /// Encerra todas as sessões; as abas continuam e recomeçam do zero.
    func killAllTerminals() {
        for s in sessions.values { s.terminate(killTmux: false) }
        if Tmux.isInstalled { Tmux.killServerNow() }
        sessions.removeAll()
        objectWillChange.send()
        flash("Todas as sessões encerradas")
    }

    /// Liga/desliga o tmux só nesta aba (útil para isolar problemas de tela). Reinicia o terminal.
    func togglePersistent(_ id: UUID) {
        guard let t = tab(id) else { return }
        let now = t.persistent ?? settings.tmuxEnabled
        let alert = NSAlert()
        alert.messageText = now ? "Desligar a sessão persistente desta aba?" : "Ligar a sessão persistente desta aba?"
        alert.informativeText = "O terminal será reiniciado (o que estiver rodando nele é encerrado)."
        alert.addButton(withTitle: "Reiniciar"); alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        updateTab(id) { $0.persistent = !now }
        restartTerminal(id)
    }

    // MARK: Limpar terminais
    /// Limpa tela e histórico do terminal selecionado.
    func clearActiveTerminal() {
        guard let s = activeSession else { return }
        s.clearScreen(); flash("Terminal limpo")
    }
    /// Limpa tela e histórico de todos os terminais abertos.
    func clearAllTerminals() {
        sessions.values.forEach { $0.clearScreen() }
        flash("\(sessions.count) terminais limpos")
    }
    /// Fecha os terminais cujo processo já terminou.
    func closeEndedTerminals() {
        let ended = currentWorkspace.tabs.filter { t in t.kind == .terminal && sessions[t.id].map { !$0.running } == true }
        ended.forEach { closeTab($0.id) }
        flash(ended.isEmpty ? "Nenhum terminal encerrado" : "\(ended.count) terminais encerrados fechados")
    }
    /// Fecha todos os terminais do workspace, menos o selecionado e os fixados.
    func closeOtherTerminals() {
        let keep = currentWorkspace.selectedTab
        let others = currentWorkspace.tabs.filter { $0.id != keep && !$0.pinned }
        others.forEach { closeTab($0.id) }
        flash("\(others.count) fechados")
    }
    /// Remove sessões tmux que não pertencem a nenhum terminal salvo (sobras de abas já fechadas).
    func cleanOrphanTmuxSessions() {
        let live = Set(workspaces.flatMap(\.tabs).map { Tmux.sessionName(for: $0.id) })
        let orphans = Tmux.sessions().filter { !live.contains($0) }
        orphans.forEach { Tmux.kill(name: $0) }
        flash(orphans.isEmpty ? "Nenhuma sessão órfã" : "\(orphans.count) sessões órfãs removidas")
    }
    /// Abre um terminal já executando a instalação do tmux pelo Homebrew.
    func installTmux() {
        guard let brew = Tmux.brewPath else {
            openWeb("https://brew.sh")
            flash("Instale o Homebrew primeiro (brew.sh) e depois volte aqui")
            return
        }
        let t = newTab(cli: .terminal, title: "Instalar tmux", persistent: false)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self?.sessions[t.id]?.sendRaw("\(brew) install tmux\r")
        }
    }

    func applyAppearanceToAll() {
        for s in sessions.values { s.applyAppearance(settings: settings) }
    }

    var activeSession: TerminalSession? {
        guard let id = currentWorkspace.selectedTab else { return nil }
        return sessions[id]
    }

    // MARK: Canvas
    static func addNode(for tab: TabModel, to ws: inout Workspace) {
        guard !ws.nodes.contains(where: { $0.tabID == tab.id }) else { return }
        let n = ws.nodes.filter { $0.kind == .tab || $0.kind == .link }.count
        let col = n % 3, row = n / 3
        ws.nodes.append(CanvasNode(kind: .tab, tabID: tab.id,
                                   x: 40 + Double(col) * 560, y: 40 + Double(row) * 380,
                                   colorHex: tab.colorHex))
    }

    func setMode(_ mode: WorkspaceMode) {
        mutateCurrent { ws in
            ws.mode = mode
            if mode == .canvas { for t in ws.tabs { Self.addNode(for: t, to: &ws) } }
        }
    }

    // MARK: Persistência
    private var stateURL: URL { PeepPaths.supportDirectory.appendingPathComponent("state.json") }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL) else { return }
        guard let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            // Não sobrescreve o estado do usuário em silêncio: guarda uma cópia antes do próximo save.
            let bak = stateURL.deletingLastPathComponent()
                .appendingPathComponent("state.json.bak-\(Int(Date().timeIntervalSince1970))")
            try? data.write(to: bak)
            Task { @MainActor [weak self] in self?.flash("Não consegui ler o estado salvo; cópia em \(bak.lastPathComponent)") }
            return
        }
        workspaces = snap.workspaces
        selectedWorkspaceID = snap.workspaces.contains { $0.id == snap.selected } ? snap.selected : (snap.workspaces.first?.id ?? UUID())
        snippets = snap.snippets
        bookmarks = snap.bookmarks
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            self?.saveInBackground()
        }
    }

    /// Fila serial: gravações em ordem, e `saveNow` espera as pendentes.
    private static let saveQueue = DispatchQueue(label: "peep.state.save", qos: .utility)

    /// Codificação e escrita saem da thread principal (o estado cresce com workspaces, notas e snippets).
    private func saveInBackground() {
        let snap = Snapshot(workspaces: workspaces, selected: selectedWorkspaceID, snippets: snippets, bookmarks: bookmarks)
        let url = stateURL
        Self.saveQueue.async { Self.write(snap, to: url) }
    }

    /// Síncrono: usado ao sair do app e antes de atualizar, quando nada pode ficar para depois.
    func saveNow() {
        let snap = Snapshot(workspaces: workspaces, selected: selectedWorkspaceID, snippets: snippets, bookmarks: bookmarks)
        let url = stateURL
        Self.saveQueue.sync { Self.write(snap, to: url) }
    }

    nonisolated private static func write(_ snap: Snapshot, to url: URL) {
        try? FileManager.default.createDirectory(at: PeepPaths.supportDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func flash(_ message: String) {
        statusMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self?.statusMessage == message { self?.statusMessage = nil }
        }
    }

    // MARK: Servidor `peep`
    struct Mission {
        enum State { case starting, submitted, failed
            var label: String { switch self { case .starting: "iniciando"; case .submitted: "prompt recebido, trabalhando"; case .failed: "falhou" } }
        }
        var id: String
        var terminal: String
        var creator: String?
        var state: State
        var since: Date
        var note: String? = nil
    }

    private func startPeepServer() {
        let s = PeepServer { [weak self] req, reply in
            Task { @MainActor in
                guard let self else { reply(.fail(.failed, "App encerrado")); return }
                reply(await self.handle(req))
            }
        }
        do { try s.start(); server = s } catch { flash("Servidor peep indisponível: \(error)") }
    }

    func stopServers() {
        server?.stop()
        remote.stop()
    }

    private func info(_ t: TabModel, _ ws: Workspace) -> PeepTerminalInfo {
        PeepTerminalInfo(id: t.shortID, title: t.displayTitle, workspace: ws.name,
                         cli: t.cli.label, running: sessions[t.id]?.running ?? false, role: t.role, cwd: t.cwd)
    }

    // MARK: Grafo do canvas (cabos)
    /// Nós ligados por cabo ao nó do tab, em qualquer direção.
    func connectedNodes(of tabID: UUID) -> [CanvasNode] {
        guard let wsID = workspaceID(of: tabID), let ws = workspaces.first(where: { $0.id == wsID }),
              let me = ws.nodes.first(where: { $0.tabID == tabID }) else { return [] }
        let ids = ws.cables.compactMap { c -> UUID? in
            c.from == me.id ? c.to : (c.to == me.id ? c.from : nil)
        }
        return ws.nodes.filter { ids.contains($0.id) }
    }

    /// Liga dois tabs do mesmo workspace por cabo (cria os nós se faltarem). Não duplica.
    @discardableResult
    func connect(_ a: UUID, _ b: UUID) -> Bool {
        guard let wsID = workspaceID(of: a), workspaceID(of: b) == wsID,
              let ta = tab(a), let tb = tab(b) else { return false }
        mutateWorkspace(wsID) { ws in
            Self.addNode(for: ta, to: &ws); Self.addNode(for: tb, to: &ws)
            guard let na = ws.nodes.first(where: { $0.tabID == a }),
                  let nb = ws.nodes.first(where: { $0.tabID == b }) else { return }
            let exists = ws.cables.contains { ($0.from == na.id && $0.to == nb.id) || ($0.from == nb.id && $0.to == na.id) }
            if !exists { ws.cables.append(Cable(from: na.id, to: nb.id)) }
        }
        return true
    }

    /// Web tab do mesmo workspace por id curto ou título (só para `peep connect`).
    func webTab(named target: String) -> TabModel? {
        let t = target.lowercased()
        let webs = workspaces.flatMap { $0.tabs.filter { $0.kind == .web } }
        return webs.first { $0.shortID == t } ?? webs.first { $0.displayTitle.lowercased() == t }
    }

    /// Navegador ligado por cabo a quem chamou (por id curto ou título, ou o primeiro ligado).
    func resolveWeb(_ target: String?, from: TabModel?) -> TabModel? {
        // Só navegadores ligados por cabo: uma página maliciosa não pode mandar o agente ler sua aba do e-mail.
        guard let f = from else { return nil }
        let linked = Set(connectedNodes(of: f.id).compactMap(\.tabID))
        let webs = workspaces.flatMap { $0.tabs.filter { $0.kind == .web && linked.contains($0.id) } }
        if let t = target?.lowercased() {
            return webs.first { $0.shortID == t } ?? webs.first { $0.displayTitle.lowercased() == t }
                ?? webs.first { $0.displayTitle.lowercased().contains(t) }
        }
        return webs.first
    }

    /// Resolve "alvo" por id curto, título exato ou parte do título. Prefere o workspace de quem chamou.
    func resolve(_ target: String, from: String?) -> TabModel? {
        let all = workspaces.flatMap { ws in ws.tabs.filter { $0.kind == .terminal }.map { (ws, $0) } }
        if let hit = all.first(where: { $0.1.shortID == target.lowercased() }) { return hit.1 }
        let fromWS = from.flatMap { f in all.first { $0.1.shortID == f }?.0.id }
        let lower = target.lowercased()
        let exact = all.filter { $0.1.title.lowercased() == lower || $0.1.displayTitle.lowercased() == lower }
        let partial = all.filter { $0.1.displayTitle.lowercased().contains(lower) }
        for group in [exact, partial] {
            if let h = group.first(where: { $0.0.id == fromWS }) ?? group.first { return h.1 }
        }
        return nil
    }

    private func response(_ r: DeliveryResult, to tab: TabModel) -> PeepResponse {
        let text = "\(tab.shortID) (\(tab.displayTitle)): \(r.message)"
        return r.ok ? PeepResponse(ok: true, code: r.code, message: text) : .fail(r.code ?? .failed, text)
    }

    func handle(_ req: PeepRequest) async -> PeepResponse {
        // Quem chama é provado pelo token secreto do PTY (PEEP_TERMINAL_TOKEN), não pelo id curto, que qualquer
        // processo pode declarar. Sem token válido, o pedido é anônimo (ex.: um script seu fora do app).
        let fromTab = req.token.flatMap { tok in
            sessions.first { $0.value.token == tok }.flatMap { tab($0.key) }
        }
        let bus = AgentEventBus.shared
        guard let cmd = req.command else { return .fail(.unknownCommand, "comando desconhecido: \(req.cmd)") }
        switch cmd {
        case .list:
            let list = workspaces.flatMap { ws in ws.tabs.filter { $0.kind == .terminal }.map { info($0, ws) } }
            return PeepResponse(ok: true, terminals: list)

        case .ask:
            guard let target = req.target, let text = req.text else { return .fail(.badRequest, "faltam argumentos") }
            guard let tab = resolve(target, from: req.from) else { return .fail(.notFound, "agente ausente ou nome ambíguo, confira o id em peep list: '\(target)'") }
            if tab.id == fromTab?.id { return .fail(.badRequest, "um terminal não pode enviar prompt para si mesmo") }
            let r = await Readiness.deliver(Orchestrator.decorate(text, from: fromTab), to: session(for: tab))
            if r.ok, let f = fromTab { bus.emit(.delegated, terminal: f.shortID, peer: tab.shortID) }
            return response(r, to: tab)

        case .read:
            guard let target = req.target else { return .fail(.badRequest, "faltou o alvo") }
            guard let tab = resolve(target, from: req.from) else { return .fail(.notFound, "terminal '\(target)' não encontrado") }
            // Ler não sobe a CLI do alvo como efeito colateral.
            guard let s = sessions[tab.id] else { return .fail(.notReady, "\(tab.shortID) ainda não foi iniciado (abra a aba)") }
            let out = s.recentText(lines: min(max(req.lines ?? 60, 1), 2000))
            if let f = fromTab, f.id != tab.id { bus.emit(.contextRead, terminal: f.shortID, peer: tab.shortID) }
            return PeepResponse(ok: true, output: out)

        case .new:
            let cli = LaunchCLI(rawValue: req.cli ?? "terminal") ?? .terminal
            let wsID = fromTab.flatMap { workspaceID(of: $0.id) }
            let t = newTab(cli: cli, title: req.text, cwd: req.cwd ?? fromTab?.cwd, in: wsID)
            _ = session(for: t)
            return PeepResponse(ok: true, message: "criado \(t.shortID) (\(t.displayTitle))")

        case .title:
            guard let me = fromTab, let text = req.text else { return .fail(.badRequest, "só funciona dentro de um terminal do app") }
            updateTab(me.id) { $0.title = text }
            return PeepResponse(ok: true, message: "título atualizado")

        case .broadcast:
            guard let text = req.text else { return .fail(.badRequest, "faltou o prompt") }
            let targets = workspaces
                .filter { ws in fromTab == nil || ws.id == workspaceID(of: fromTab!.id) }
                .flatMap { $0.tabs.filter { $0.kind == .terminal && $0.id != fromTab?.id } }
            // Em paralelo: cada entrega espera o próprio agente ficar pronto.
            let results = await withTaskGroup(of: (TabModel, DeliveryResult).self) { group in
                for t in targets {
                    let s = session(for: t)
                    group.addTask { @MainActor in (t, await Readiness.deliver(Orchestrator.decorate(text, from: fromTab), to: s)) }
                }
                var all: [(TabModel, DeliveryResult)] = []
                for await r in group { all.append(r) }
                return all
            }
            if let f = fromTab { for (t, r) in results where r.ok { bus.emit(.delegated, terminal: f.shortID, peer: t.shortID) } }
            let lines = results.map { "- " + response($0.1, to: $0.0).message! }
            let sent = results.filter { $0.1.ok }.count
            return PeepResponse(ok: sent > 0 || results.isEmpty,
                                message: "enviado a \(sent) de \(results.count) terminais\n" + lines.joined(separator: "\n"))

        case .check, .context:
            guard let target = req.target else { return .fail(.badRequest, "faltou o alvo") }
            guard let tab = resolve(target, from: req.from) else { return .fail(.notFound, "terminal '\(target)' não encontrado") }
            let n = req.lines ?? (cmd == .check ? 40 : 300)
            guard let s = sessions[tab.id] else { return .fail(.notReady, "\(tab.shortID) ainda não foi iniciado (abra a aba)") }
            let out: String
            if tab.cli == .claude || s.transcriptPath != nil {
                let tp = s.transcriptPath
                let cwd = tab.cwd
                let maxMsgs = cmd == .check ? 8 : 30
                let maxChars = cmd == .check ? 6_000 : 24_000
                if let clean = await ContextSources.offMain({ TranscriptReader.read(path: tp, cwd: cwd, maxMessages: maxMsgs, maxChars: maxChars) }), !clean.isEmpty {
                    out = clean
                } else {
                    out = s.recentText(lines: min(max(n, 1), 2000))
                }
            } else {
                out = s.recentText(lines: min(max(n, 1), 2000))
            }
            if let f = fromTab, f.id != tab.id { bus.emit(.contextRead, terminal: f.shortID, peer: tab.shortID) }
            return PeepResponse(ok: true, output: out)

        case .connect:
            guard let me = fromTab else { return .fail(.badRequest, "só funciona dentro de um terminal do app") }
            guard let target = req.target, let tab = resolve(target, from: req.from) ?? webTab(named: target)
            else { return .fail(.notFound, "alvo '\(req.target ?? "")' não encontrado") }
            guard tab.id != me.id else { return .fail(.badRequest, "não dá para ligar um terminal a ele mesmo") }
            guard connect(me.id, tab.id) else { return .fail(.badRequest, "os dois precisam estar no mesmo workspace") }
            return PeepResponse(ok: true, message: "cabo criado: \(me.shortID) ↔ \(tab.shortID)")

        case .role:
            guard let me = fromTab, let text = req.text, !text.isEmpty else { return .fail(.badRequest, "uso: peep role \"Papel\" (dentro de um terminal do app)") }
            updateTab(me.id) { $0.role = text }
            return PeepResponse(ok: true, message: "papel: \(text)")

        case .note:
            guard let me = fromTab else { return .fail(.badRequest, "só funciona dentro de um terminal do app") }
            let notes = connectedNodes(of: me.id).filter { $0.kind == .note }
            guard let note = notes.first, let wsID = workspaceID(of: me.id) else { return .fail(.notFound, "nenhuma nota ligada a este terminal (ligue com o 🔗 no canvas)") }
            switch req.args?.first {
            case "write":
                let text = req.args!.dropFirst().joined(separator: " ")
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .fail(.badRequest, "texto vazio apagaria o briefing; use peep note write \"texto\"")
                }
                mutateWorkspace(wsID) { ws in if let i = ws.nodes.firstIndex(where: { $0.id == note.id }) { ws.nodes[i].text = text } }
                return PeepResponse(ok: true, message: "nota atualizada")
            case nil, "read":
                return PeepResponse(ok: true, output: notes.map(\.text).joined(separator: "\n\n---\n\n"))
            default: return .fail(.badRequest, "uso: peep note read | write \"texto\"")
            }

        case .folder, .file:
            guard let me = fromTab else { return .fail(.badRequest, "só funciona dentro de um terminal do app") }
            let kind: CanvasNode.Kind = cmd == .folder ? .folder : .file
            guard let node = connectedNodes(of: me.id).first(where: { $0.kind == kind }) else {
                return .fail(.notFound, "nenhum nó de \(cmd == .folder ? "pasta" : "arquivo") ligado a este terminal")
            }
            let path = (node.text as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard !node.text.isEmpty, path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
                  isDir.boolValue == (cmd == .folder) else {
                return .fail(.notFound, "o nó ligado não aponta para \(cmd == .folder ? "uma pasta" : "um arquivo") existente: \"\(node.text)\"")
            }
            let sensitiveOK = req.args?.contains("--sensitive") == true
            let args = (req.args ?? []).filter { $0 != "--sensitive" }
            switch (cmd, args.first) {
            case (_, "path"): return PeepResponse(ok: true, output: path)
            case (.folder, nil), (.folder, "list"): return PeepResponse(ok: true, output: await ContextSources.offMain { ContextSources.manifest(path) })
            case (.folder, "read"):
                guard args.count >= 2 else { return .fail(.badRequest, "uso: peep folder read \"<glob>\"") }
                let glob = args[1]
                return PeepResponse(ok: true, output: await ContextSources.offMain { ContextSources.read(path, glob: glob) })
            case (.file, nil), (.file, "read"):
                if ContextSources.isSensitive(path) && !sensitiveOK {
                    return .fail(.badRequest, "arquivo sensível: confirme com peep file read --sensitive")
                }
                guard let text = await ContextSources.offMain({ ContextSources.readText(path) }) else { return .fail(.failed, "não consegui ler (binário ou inexistente): \(path)") }
                return PeepResponse(ok: true, output: text)
            default: return .fail(.badRequest, "uso: peep folder list|path|read <glob> · peep file path|read")
            }

        case .skill:
            return PeepResponse(ok: true, output: Orchestrator.skillText)

        case .spawn:
            // Modo missão: abre um agente, liga a quem pediu e entrega a tarefa. Retorno ok = prompt recebido, não trabalho feito.
            guard let role = req.text, let task = req.args?.first, !task.isEmpty else { return .fail(.badRequest, "uso: peep spawn \"Papel\" \"tarefa\"") }
            let cli = LaunchCLI(rawValue: req.cli ?? "claude") ?? .claude
            guard cli != .terminal else { return .fail(.pureShell, "spawn precisa de uma CLI de IA") }
            let wsID = fromTab.flatMap { workspaceID(of: $0.id) }
            var t = newTab(cli: cli, title: role, cwd: req.cwd ?? fromTab?.cwd, in: wsID)
            // `req.mode` é ignorado de propósito: "sem aprovações" só liga por ação humana na UI (PlanPreview).
            // Um agente comprometido não pode abrir outro agente sem aprovações pelo socket.
            updateTab(t.id) { $0.role = role }
            t = tab(t.id) ?? t
            if let f = fromTab { connect(f.id, t.id) }
            let id = String(UUID().uuidString.prefix(8)).lowercased()
            missions = missions.filter { Date().timeIntervalSince($0.value.since) < 86_400 }
            missions[id] = Mission(id: id, terminal: t.shortID, creator: fromTab?.shortID, state: .starting, since: Date())
            bus.emit(.missionCreated, terminal: t.shortID, peer: fromTab?.shortID, detail: id)
            let r = await Readiness.deliver(Orchestrator.decorate(task, from: fromTab), to: session(for: t))
            missions[id]?.state = r.ok ? .submitted : .failed
            missions[id]?.note = r.message
            if !r.ok { bus.emit(.missionFailed, terminal: t.shortID, detail: id) }
            if r.ok, let f = fromTab { bus.emit(.delegated, terminal: f.shortID, peer: t.shortID) }
            let text = "missão \(id) · agente \(t.shortID) (\(role)): \(r.message)\nacompanhe com: peep spawn-status \(id)"
            return r.ok ? PeepResponse(ok: true, code: r.code, message: text) : .fail(r.code ?? .failed, text)

        case .spawnStatus:
            guard let id = req.target, let m = missions[id] else { return .fail(.notFound, "missão '\(req.target ?? "")' não encontrada") }
            let done = bus.recent.contains { $0.terminal == m.terminal && $0.kind == .responseCompleted && $0.date >= m.since }
            let ended = !(workspaces.flatMap(\.tabs).first { $0.shortID == m.terminal }.flatMap { sessions[$0.id]?.running } ?? false)
            let state = ended ? "terminal encerrado" : (m.state == .submitted && done ? "respondeu (a CLI concluiu um turno)" : m.state.label)
            return PeepResponse(ok: true, message: "missão \(id) · agente \(m.terminal): \(state)" + (m.note.map { "\n\($0)" } ?? ""))

        case .portal:
            var args = req.args ?? []
            var target: String? = nil
            if let first = args.first, !Portal.actions.contains(first) { target = first; args.removeFirst() }
            guard let action = args.first else { return .fail(.badRequest, "uso: peep portal [<navegador>] <ação> …") }
            guard fromTab != nil else { return .fail(.badRequest, "o portal só funciona de dentro de um terminal do app") }
            guard let webTab = resolveWeb(target, from: fromTab) else {
                return .fail(.notFound, target == nil ? "nenhum navegador ligado a este terminal (ligue com o 🔗 ou passe o nome)" : "navegador '\(target!)' não encontrado")
            }
            return await Portal.run(action, Array(args.dropFirst()), on: webSession(for: webTab))

        case .event:
            // Hooks da CLI. Responde rápido e nunca falha alto: não pode atrapalhar o agente.
            guard let me = fromTab else { return PeepResponse(ok: true) }
            if let tp = req.transcriptPath, !tp.isEmpty { sessions[me.id]?.transcriptPath = tp }
            switch req.text {
            case "prompt": bus.emit(.promptConfirmed, terminal: me.shortID, detail: "hook")
                PermissionCenter.shared.resolveFor(terminal: me.shortID)
            case "tool": bus.emit(.toolUse, terminal: me.shortID, detail: req.detail)
                PermissionCenter.shared.resolveFor(terminal: me.shortID, olderThan: 2)   // seguiu em frente: respondeu no terminal
            case "stop": bus.emit(.responseCompleted, terminal: me.shortID)
                PermissionCenter.shared.resolveFor(terminal: me.shortID)
            case "permission":
                // detail = JSON {tool, input}. Devolve o id do pedido; o `peep` espera a decisão com permission-wait.
                var tool = "ferramenta", preview = ""
                if let d = req.detail?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    tool = o["tool"] as? String ?? tool
                    preview = PermissionCenter.preview(tool: tool, input: o["input"] as? [String: Any] ?? [:])
                }
                // Modo Automático: aprova sozinho o que não é perigoso. O perigoso segue para você, com o motivo.
                if me.autoApprove == true {
                    let input = (req.detail?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["input"] as? [String: Any] ?? [:]
                    let hosts = settings.dangerHosts.split(whereSeparator: { ",\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
                    let findings = await DangerRules.check(tool: tool, input: input, cwd: me.cwd, hosts: hosts)
                    if findings.isEmpty {
                        let id = PermissionCenter.shared.register(terminal: me.shortID, tool: tool, preview: preview, quiet: true)
                        PermissionCenter.shared.decide(id, .allow)
                        return PeepResponse(ok: true, message: id)
                    }
                    let why = findings.map { "\($0.label): \($0.detail)" }.joined(separator: " | ")
                    let id = PermissionCenter.shared.register(terminal: me.shortID, tool: tool, preview: "⚠︎ \(why) — \(preview)")
                    return PeepResponse(ok: true, message: id)
                }
                let id = PermissionCenter.shared.register(terminal: me.shortID, tool: tool, preview: preview)
                return PeepResponse(ok: true, message: id)
            case "permission-wait":
                guard let id = req.detail else { return PeepResponse(ok: true, output: "terminal") }
                let d = await PermissionCenter.shared.wait(id, timeout: 20)
                return PeepResponse(ok: true, output: d?.rawValue ?? "pending")
            default: return .fail(.badRequest, "evento desconhecido: \(req.text ?? "")")
            }
            return PeepResponse(ok: true)

        case .task:
            return await taskBoard.handle(req.args ?? [], from: fromTab, state: self)

        case .doctor:
            if let me = fromTab {
                let role = me.role.map { " · papel: \($0)" } ?? ""
                return PeepResponse(ok: true, output: "conectado · terminal \(me.shortID) (\(me.displayTitle), \(me.cli.rawValue))\(role)\nsocket: \(PeepPaths.socketPath)\nmailbox: \(PeepPaths.mailboxDirectory)")
            }
            return PeepResponse(ok: true, output: "conectado (chamada externa, sem PEEP_TERMINAL_TOKEN)\nsocket: \(PeepPaths.socketPath)\nmailbox: \(PeepPaths.mailboxDirectory)")

        case .events:
            let term = req.target.flatMap { resolve($0, from: req.from)?.shortID }
            if req.target != nil && term == nil { return .fail(.notFound, "terminal '\(req.target!)' não encontrado") }
            let list = bus.events(for: term, limit: min(max(req.lines ?? 40, 1), 2000)).map(\.info)
            return PeepResponse(ok: true, events: list)
        }
    }
}
