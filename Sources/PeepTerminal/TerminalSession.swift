import AppKit
import Combine
import PeepCore
import SwiftTerm

extension Notification.Name {
    static let peepOpenURL = Notification.Name("peepOpenURL")
}

/// Um terminal vivo: a view do SwiftTerm + o processo (PTY) + um buffer de saída
/// que permite a outros agentes lerem o que apareceu (peep read).
final class TerminalSession: NSObject, ObservableObject, LocalProcessDelegate, TerminalViewDelegate {
    let tabID: UUID
    let shortID: String
    let view: TerminalView
    private var process: LocalProcess!
    private var outputBuffer = Data()
    private let maxBuffer = 512 * 1024
    private let tab: TabModel
    private var cols = 80
    private var rows = 24
    private let useTmux: Bool

    @Published private(set) var running = false
    @Published var liveTitle = ""
    var onExit: (() -> Void)?

    var cli: LaunchCLI { tab.cli }
    /// Segredo do terminal, só no ambiente do PTY. Identifica quem chama o socket (ver AppState.handle).
    /// Persistido por terminal: uma sessão tmux reanexada depois de reiniciar o app continua com o mesmo token.
    let token: String
    /// Nome da sessão tmux deste terminal (nil = sem persistência).
    private(set) var tmuxName: String?
    private(set) var startedAt: Date?
    private(set) var lastOutputAt: Date?
    /// Caminho do transcript JSONL reportado pelos hooks da CLI (usado por `peep check`/`context`).
    var transcriptPath: String?
    /// Total de bytes recebidos do PTY desde o início (o buffer em si tem teto).
    private(set) var bytesReceived = 0
    // Heurística de atividade de tela: bytes no último segundo e estado anunciado.
    private var windowBytes = 0
    private var screenActive = false
    private var activityTimer: Timer?

    init(tab: TabModel, settings: AppSettings) {
        self.tab = tab
        self.tabID = tab.id
        self.shortID = tab.shortID
        self.token = SessionTokens.token(for: tab.id)
        self.useTmux = tab.kind == .terminal && (tab.persistent ?? settings.tmuxEnabled) && Tmux.isInstalled
        var opts = TerminalOptions.default
        opts.regionalIndicatorWidth = .narrow   // casa com o tmux (wcwidth) e evita o cursor "andar" em linhas com bandeiras/emoji
        self.view = TerminalView(frame: NSRect(x: 0, y: 0, width: 720, height: 420), font: nil, options: opts)
        super.init()
        view.terminalDelegate = self
        applyAppearance(settings: settings)
        process = LocalProcess(delegate: self, dispatchQueue: .main)
    }

    // MARK: Aparência
    func applyAppearance(settings: AppSettings) {
        settings.theme.apply(to: view)
        if Tmux.isInstalled { Tmux.syncColors(settings.theme) }
        let size = CGFloat(settings.fontSize)
        view.font = NSFont(name: settings.fontName, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        // API pública do SwiftTerm 1.99: mesmo valor não realoca o buffer.
        view.changeScrollback(settings.scrollbackLines)
        view.scrollSensitivity = CGFloat(settings.scrollSensitivity)
    }

    // MARK: Ciclo de vida
    func start() {
        guard !running else { return }
        var env = ProcessInfo.processInfo.environment
        // Aberto de dentro de uma sessão do Claude Code, o app herda o ambiente dela (sessão, proxy, token).
        // O agente filho acharia que é sub-sessão e perderia o login: começa limpo.
        if env["CLAUDECODE"] != nil {
            for key in env.keys where key.hasPrefix("CLAUDE") { env[key] = nil }
            env["ANTHROPIC_BASE_URL"] = nil
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["LANG"] = env["LANG"] ?? "pt_BR.UTF-8"
        env["TERM_PROGRAM"] = "PeepTerminal"
        env["PEEP_TERMINAL_ID"] = shortID
        env["PEEP_TERMINAL_TOKEN"] = token
        env["PEEP_CWD"] = tab.cwd
        env["PEEP_BRIDGE_MAILBOX"] = PeepPaths.mailboxDirectory
        var peepPath: String?
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() {
            peepPath = exe.appendingPathComponent("peep").path
            env["PEEP_CLI"] = peepPath
            let toolsDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin").path
            env["PATH"] = exe.path + ":" + toolsDir + ":" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        }
        let envList = env.map { "\($0.key)=\($0.value)" }

        let shell = env["SHELL"] ?? "/bin/zsh"
        var script = "cd \"$PEEP_CWD\" 2>/dev/null || cd ~; "
        if var cmd = tab.cli.command {
            if let m = tab.model, !m.isEmpty {
                cmd += (tab.cli == .claude ? " --model " : " -m ") + ClaudeHooks.shellQuote(m)
            }
            if let flag = (tab.launchMode ?? .normal).flag(for: tab.cli) { cmd += " " + flag }
            // Claude Code: hooks avisam o app quando o prompt chega e quando uma ferramenta roda.
            if tab.cli == .claude, let hooks = ClaudeHooks.settingsFile(peepPath: peepPath) {
                cmd += " --settings \(ClaudeHooks.shellQuote(hooks))"
            }
            script += "\(cmd); "
        }
        script += "exec \"$SHELL\" -l -i"
        if useTmux {
            // O tmux guarda o processo: se o app cair, a sessão segue viva e este terminal reanexa nela.
            let name = Tmux.sessionName(for: tabID)
            var vars = ["PEEP_TERMINAL_ID": shortID, "PEEP_TERMINAL_TOKEN": token, "PEEP_CWD": tab.cwd,
                        "PEEP_BRIDGE_MAILBOX": PeepPaths.mailboxDirectory,
                        "TERM_PROGRAM": "PeepTerminal", "PATH": env["PATH"] ?? "/usr/bin:/bin"]
            if let peepPath { vars["PEEP_CLI"] = peepPath }
            let envFile = Tmux.writeEnvFile(name: name, vars: vars)
            if let attach = Tmux.attachCommand(name: name, envFile: envFile, inner: script) {
                tmuxName = name
                script = attach
            }
        }
        process.startProcess(executable: shell, args: ["-l", "-i", "-c", script],
                             environment: envList, execName: nil)
        running = true
        startedAt = Date()
        emit(.terminalStarted, detail: tab.cli.label)
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickActivity() }
        }
    }

    /// `killTmux`: false ao sair do app (a sessão fica viva para reanexar); true ao fechar o terminal de vez.
    func terminate(killTmux: Bool = true) {
        if running { process.terminate() }
        if killTmux, let name = tmuxName { Tmux.kill(name: name) }
        markEnded()
    }

    /// Limpa a tela e o histórico. Em terminal de shell também pede ao prompt para redesenhar (Ctrl-L);
    /// em CLIs de IA (TUI) só zera o histórico, para não interferir no que estão desenhando.
    func clearScreen() {
        view.feed(text: "\u{1B}[3J")
        if cli == .terminal {
            view.feed(text: "\u{1B}[2J\u{1B}[H")
            sendRaw("\u{0C}")
        }
        if let name = tmuxName { Tmux.clearHistory(name: name) }
        outputBuffer.removeAll()
    }

    private func markEnded() {
        guard running else { return }
        running = false
        activityTimer?.invalidate(); activityTimer = nil
        emit(.terminalEnded)
    }

    private func emit(_ kind: AgentEvent.Kind, detail: String? = nil) {
        let id = shortID
        MainActor.assumeIsolated { AgentEventBus.shared.emit(kind, terminal: id, detail: detail) }
    }

    /// Mais de ~200 bytes/s = tela ativa; 4 s sem saída = tela quieta. É estimativa, não estado real da CLI.
    private func tickActivity() {
        let quietFor = lastOutputAt.map { Date().timeIntervalSince($0) } ?? .infinity
        if !screenActive && windowBytes > 200 {
            screenActive = true; emit(.screenActive)
        } else if screenActive && quietFor >= 4 {
            screenActive = false; emit(.screenQuiet)
        }
        windowBytes = 0
    }

    // MARK: Entrada / saída
    func sendRaw(_ text: String) {
        guard running else { return }
        process.send(data: Array(text.utf8)[...])
    }

    /// Envia um prompt completo como "colar" (bracketed paste) e confirma com Enter,
    /// para que prompts de várias linhas cheguem inteiros ao agente.
    /// Tira caracteres de controle de um prompt vindo de fora (peep ask, briefing). Sem isso, um `ESC[201~`
    /// fecharia o bracketed paste e o resto viraria teclas cruas (modo bash do Claude, Shift+Tab, Ctrl+C).
    static func sanitize(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { u in
            u == "\n" || u == "\t" || !(u.value < 0x20 || u.value == 0x7F || (0x80...0x9F).contains(u.value))
        }))
    }

    func submit(_ prompt: String) {
        sendRaw("\u{1B}[200~" + Self.sanitize(prompt) + "\u{1B}[201~")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self?.sendRaw("\r")
        }
    }

    func focus() { view.window?.makeFirstResponder(view) }

    /// Digita texto no terminal como uma colagem (respeita o modo de colagem do programa que está rodando).
    func typeText(_ text: String) {
        guard running else { return }
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        pb.clearContents(); pb.setString(text, forType: .string)
        view.paste(self)
        pb.clearContents()
        if let saved { pb.setString(saved, forType: .string) }
    }

    /// Insere caminhos de arquivos (imagens, pastas…) no prompt, escapados, sem apertar Enter.
    func insertPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        typeText(urls.map { ImageSender.escape($0.path) }.joined(separator: " ") + " ")
        focus()
    }

    /// Copia o texto selecionado na tela. false = não havia seleção.
    func copySelection() -> Bool {
        guard view.selectionActive else { return false }
        view.copy(self)
        return true
    }

    /// Copia o que está na tela do terminal (texto simples, sem cores).
    func copyScreen() -> Bool {
        let text = recentText(lines: 2000)
        guard !text.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    /// Pasta em que o shell deste terminal está agora.
    func currentDirectory() async -> String? {
        let name = tmuxName
        let pid = process.shellPid
        return await Task.detached { () -> String? in
            if let name { return Tmux.paneDirectory(name: name) }
            guard pid > 0 else { return nil }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            p.arguments = ["-a", "-d", "cwd", "-p", String(pid), "-Fn"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
        }.value
    }

    /// Só mostra texto na tela (nada vai ao processo). Usado pela simulação do Office.
    func display(_ text: String) {
        view.feed(text: text.replacingOccurrences(of: "\n", with: "\r\n"))
    }

    /// Texto como aparece na tela (o SwiftTerm já resolveu cursor e redesenho das TUIs como Claude e Codex).
    /// Cai no buffer bruto do PTY se a tela ainda estiver vazia.
    func recentText(lines: Int) -> String {
        // Copia só a tela viva + `lines` linhas de histórico, não o buffer inteiro (até 10 mil linhas).
        // A prontidão dos agentes chama isto várias vezes por segundo na thread principal.
        let want = max(1, lines)
        let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: want))
        var rows = (snapshot?.rows ?? []).map {
            $0.text.replacingOccurrences(of: "\0", with: "").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        while rows.last?.isEmpty == true { rows.removeLast() }
        if !rows.isEmpty { return rows.suffix(max(1, lines)).joined(separator: "\n") }
        return rawRecentText(lines: lines)
    }

    // MARK: Buscar e exportar (ideias do Motty: find no terminal e log de sessão)

    /// Ações da barra de busca nativa do SwiftTerm (mesma do menu Editar de apps AppKit).
    func find(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        focus()
        view.performTextFinderAction(item)
    }

    /// Salva a tela e o histórico (até `maxLines` linhas) num arquivo de texto escolhido pelo usuário.
    @MainActor
    func exportOutput(maxLines: Int = 100_000) -> String? {
        let text = recentText(lines: maxLines)
        guard !text.isEmpty else { return nil }
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))
        panel.nameFieldStringValue = "peep-\(shortID)-\(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try text.write(to: url, atomically: true, encoding: .utf8); return url.lastPathComponent }
        catch { return nil }
    }

    private func rawRecentText(lines: Int) -> String {
        let raw = String(decoding: outputBuffer, as: UTF8.self)
        let clean = TerminalSession.stripANSI(raw)
        let all = clean.components(separatedBy: "\n")
            .map { line -> String in line.components(separatedBy: "\r").last ?? line }
        let tail = all.suffix(max(1, lines))
        return tail.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let ansiRegex = try! NSRegularExpression(
        pattern: "\u{1B}\\[[0-9;?<>=]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)|\u{1B}[()][A-Za-z0-9]|\u{1B}[=>78]")
    static func stripANSI(_ s: String) -> String {
        let r = NSRange(s.startIndex..., in: s)
        return ansiRegex.stringByReplacingMatches(in: s, range: r, withTemplate: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    // MARK: LocalProcessDelegate
    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        markEnded()
        onExit?()
    }

    func dataReceived(slice: ArraySlice<UInt8>) {
        view.feed(byteArray: slice)
        lastOutputAt = Date()
        bytesReceived += slice.count
        windowBytes += slice.count
        outputBuffer.append(contentsOf: slice)
        // Corta com folga: sem ela, cada pedaço de saída movia ~512 KB na thread principal.
        if outputBuffer.count > maxBuffer + maxBuffer / 4 {
            outputBuffer.removeFirst(outputBuffer.count - maxBuffer)
        }
    }

    func getWindowSize() -> winsize {
        return winsize(ws_row: UInt16(max(1, rows)), ws_col: UInt16(max(1, cols)),
                       ws_xpixel: UInt16(max(0, view.frame.width)), ws_ypixel: UInt16(max(0, view.frame.height)))
    }

    // MARK: TerminalViewDelegate
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        cols = newCols; rows = newRows
        guard running else { return }
        var size = getWindowSize()
        _ = ioctl(process.childfd, TIOCSWINSZ, &size)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        liveTitle = title
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard running else { return }
        process.send(data: data)
    }

    func scrolled(source: TerminalView, position: Double) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) {
            if url.scheme == "http" || url.scheme == "https" {
                NotificationCenter.default.post(name: .peepOpenURL, object: url)
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
        }
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
