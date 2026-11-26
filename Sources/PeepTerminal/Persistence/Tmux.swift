import Foundation
import PeepCore

/// Sessões que sobrevivem a queda do app: cada terminal roda dentro de um tmux num servidor próprio
/// (`tmux -L peep`), separado do tmux pessoal do usuário. Se o Peep Terminal fechar ou travar, o servidor
/// continua vivo; ao reabrir, o terminal reanexa à mesma sessão (processos, histórico e CLIs de IA intactos).
enum Tmux {
    static let socket = "peep"

    /// tmux não vem com o macOS: normalmente instalado pelo Homebrew.
    static var path: String? {
        ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static var isInstalled: Bool { path != nil }

    static func sessionName(for tabID: UUID) -> String { "peep-" + String(tabID.uuidString.prefix(8)).lowercased() }

    // MARK: Arquivos de apoio (config e variáveis de ambiente por sessão)
    private static var dir: URL { PeepPaths.supportDirectory.appendingPathComponent("tmux", isDirectory: true) }
    static var configURL: URL { dir.appendingPathComponent("peep-tmux.conf") }

    /// Cores do tema do terminal no formato do tmux. É o que o tmux responde quando um app (Codex, vim, bat…)
    /// pergunta "qual o fundo do terminal?" (OSC 10/11). Sem isso o tmux responde com as cores de quando a
    /// sessão foi anexada e, depois de trocar de tema, apps como o Codex acham que o terminal é escuro
    /// e pintam caixas escuras com texto escuro (ilegível).
    static func colorStyle(for theme: TerminalTheme) -> String {
        func hex(_ v: UInt32) -> String { String(format: "#%06X", v) }
        return "fg=\(hex(theme.foreground)),bg=\(hex(theme.background))"
    }

    private static var appliedStyle: String?

    /// Envia as cores do tema ao servidor tmux que já está rodando (só se mudaram desde a última vez).
    static func syncColors(_ theme: TerminalTheme) {
        let style = colorStyle(for: theme)
        guard style != appliedStyle else { return }
        // Sem servidor rodando, quem vale é a config (lida quando o servidor sobe).
        let applied = run(["set-option", "-g", "window-style", style]).ok
        if applied || sessions().isEmpty { appliedStyle = style }
    }

    static var config: String {
        let mouse = UserDefaults.standard.bool(forKey: "tmuxMouse") ? "on" : "off"
        let style = colorStyle(for: TerminalTheme.theme(id: UserDefaults.standard.string(forKey: "themeID") ?? "adl-dark"))
        return """
    # Gerado pelo Peep Terminal. Sem barra de status: o terminal parece um terminal comum.
    set -g status off
    set -g mouse \(mouse)
    set -g history-limit 50000
    set -g escape-time 10
    set -g focus-events on
    set -g set-clipboard on
    set -g default-terminal "screen-256color"
    set -ga terminal-overrides ",xterm-256color:Tc"
    set -g detach-on-destroy on
    set -g window-style "\(style)"
    # Selecionar com o mouse e soltar copia direto para a área de transferência do macOS.
    bind -T copy-mode MouseDragEnd1Pane send-keys -X copy-pipe-and-cancel "pbcopy"
    bind -T copy-mode-vi MouseDragEnd1Pane send-keys -X copy-pipe-and-cancel "pbcopy"
    bind -T copy-mode DoubleClick1Pane select-pane \\; send-keys -X select-word \\; send-keys -X copy-pipe-and-cancel "pbcopy"
    bind -T copy-mode-vi DoubleClick1Pane select-pane \\; send-keys -X select-word \\; send-keys -X copy-pipe-and-cancel "pbcopy"

    """
    }

    @discardableResult
    static func prepareFiles() -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if (try? String(contentsOf: configURL)) != config { try? config.write(to: configURL, atomically: true, encoding: .utf8) }
        return true
    }

    /// Variáveis do Peep (id, token, caminho do CLI) vão num arquivo 0600 lido pelo shell da sessão.
    /// Assim o token não aparece na linha de comando (ps) e sessões reanexadas depois de um reinício não herdam um token velho.
    static func writeEnvFile(name: String, vars: [String: String]) -> URL {
        prepareFiles()
        let url = dir.appendingPathComponent("\(name).env")
        let body = vars.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shellQuote($0.value))" }.joined(separator: "\n") + "\n"
        try? body.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: Comandos
    @discardableResult
    static func run(_ args: [String]) -> (ok: Bool, out: String) {
        guard let tmux = path else { return (false, "") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tmux)
        p.arguments = ["-L", socket] + args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return (false, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }

    static func sessions() -> [String] {
        let r = run(["list-sessions", "-F", "#{session_name}"])
        return r.ok ? r.out.split(separator: "\n").map(String.init).filter { $0.hasPrefix("peep-") } : []
    }
    static func exists(_ name: String) -> Bool { run(["has-session", "-t", name]).ok }

    static func kill(name: String) {
        DispatchQueue.global().async {
            run(["kill-session", "-t", name])
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(name).env"))
        }
    }
    static func clearHistory(name: String) {
        DispatchQueue.global().async { run(["clear-history", "-t", name]) }
    }
    /// Encerra na hora (sem fila), para reiniciar um terminal sem corrida com a sessão nova.
    static func killNow(name: String) {
        run(["kill-session", "-t", name])
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(name).env"))
    }
    static func killServerNow() { run(["kill-server"]) }
    /// Reaplica a configuração (mouse, copiar…) no servidor que já está rodando.
    static func reload() {
        DispatchQueue.global().async {
            prepareFiles()
            run(["source-file", configURL.path])
        }
    }
    /// Pasta atual do painel da sessão.
    static func paneDirectory(name: String) -> String? {
        let r = run(["display-message", "-p", "-t", name, "#{pane_current_path}"])
        let p = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && !p.isEmpty ? p : nil
    }
    /// Desliga o servidor inteiro (encerra todas as sessões).
    static func killServer() { DispatchQueue.global().async { run(["kill-server"]) } }

    /// Linha de comando que o shell do PTY executa para criar/reanexar a sessão.
    static func attachCommand(name: String, envFile: URL, inner: String) -> String? {
        guard let tmux = path else { return nil }
        prepareFiles()
        let wrapped = ". \(shellQuote(envFile.path)); \(inner)"
        return "exec \(shellQuote(tmux)) -L \(socket) -f \(shellQuote(configURL.path)) -u new-session -A -s \(name) -c \"$PEEP_CWD\" \(shellQuote(wrapped))"
    }
}

/// Token por terminal que sobrevive a reinícios (necessário para reanexar a uma sessão tmux antiga e o `peep` continuar autenticado).
enum SessionTokens {
    private static var url: URL { PeepPaths.supportDirectory.appendingPathComponent("tokens.json") }
    private static var cache: [String: String]? = nil

    private static func load() -> [String: String] {
        if let c = cache { return c }
        let d = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = d; return d
    }
    private static func save(_ d: [String: String]) {
        cache = d
        try? FileManager.default.createDirectory(at: PeepPaths.supportDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(d) {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
    static func token(for id: UUID) -> String {
        var d = load()
        if let t = d[id.uuidString] { return t }
        let t = (0..<4).map { _ in String(format: "%08x", UInt32.random(in: .min ... .max)) }.joined()
        d[id.uuidString] = t; save(d); return t
    }
    static func forget(_ id: UUID) { var d = load(); d[id.uuidString] = nil; save(d) }
}
