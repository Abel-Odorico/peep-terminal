import Foundation
import PeepCore

/// Resultado tipado de entregar um prompt a um agente. Nunca há reenvio automático:
/// se não confirmou, quem chamou decide o que fazer depois de olhar o terminal.
enum DeliveryResult {
    case delivered(String)      // como foi confirmado (hook da CLI ou tela)
    case unconfirmed            // texto e Enter enviados, sem sinal de que a CLI aceitou
    case notReady(String)
    case pureShell
    case failed(String)

    var ok: Bool { if case .delivered = self { return true }; if case .unconfirmed = self { return true }; return false }

    var message: String {
        switch self {
        case .delivered(let how): return "envio confirmado (\(how))"
        case .unconfirmed: return "texto e Enter enviados; a CLI não confirmou. Confira o terminal antes de repetir"
        case .notReady(let why): return "o agente não ficou pronto: \(why). Nada foi enviado"
        case .pureShell: return "o terminal é um shell puro, sem agente de IA. Nada foi enviado"
        case .failed(let why): return "falha no envio: \(why)"
        }
    }

    var code: PeepErrorCode? {
        switch self {
        case .delivered: return nil
        case .unconfirmed: return .unconfirmed
        case .notReady: return .notReady
        case .pureShell: return .pureShell
        case .failed: return .failed
        }
    }
}

/// Sinais na tela que indicam o estado de cada CLI. São heurísticas: as CLIs mudam a interface entre versões.
@MainActor
enum Readiness {
    struct Profile {
        var ready: [String]      // aparece quando a caixa de entrada está esperando texto
        var working: [String]    // aparece enquanto o agente processa
    }

    static func profile(for cli: LaunchCLI) -> Profile? {
        switch cli {
        case .claude: return Profile(ready: ["? for shortcuts", "bypass permissions", "accept edits", "plan mode", "│ >"],
                                     working: ["esc to interrupt", "tokens ·"])
        case .codex:  return Profile(ready: ["⏎ send", "context left", "Ctrl+J newline", "? for shortcuts"],
                                     working: ["esc to interrupt", "Working"])
        case .gemini: return Profile(ready: ["Type your message", "context left)"],
                                     working: ["esc to cancel"])
        case .terminal: return nil
        }
    }

    /// Qual CLI de IA está de fato na tela. Cobre o caso de alguém ter digitado `claude` num shell puro.
    static func detectCLI(_ s: TerminalSession) -> LaunchCLI? {
        if s.cli != .terminal { return s.cli }
        let screen = s.recentText(lines: 40)
        return [.claude, .codex, .gemini].first { cli in
            profile(for: cli)!.ready.contains { screen.contains($0) }
        }
    }

    /// Telas que pedem uma decisão humana (confiança na pasta, login, tema). Prompt enviado aqui cairia no diálogo.
    static let blocking = ["Do you trust", "trust the files", "Yes, proceed", "Press Enter to continue",
                           "Select login method", "Choose the text style", "Allow Codex to work",
                           "Sign in with", "Login with",
                           // Menus de escolha (avisos de conta, atualização): o texto cairia no menu.
                           "Press a number to choose", "esc to dismiss", "Press enter to confirm",
                           "Enter to confirm", "↑/↓ to navigate", "enter continue", "esc skip",
                           "Update available", "Update now"]

    /// Menu numerado com cursor ("› 1. Update now", "❯ 1. Yes"): Enter escolheria uma opção.
    private static let menuRegex = try! NSRegularExpression(pattern: "^\\s*[›❯>]\\s*\\d+\\.\\s", options: .anchorsMatchLines)

    static func isBlocked(_ screen: String) -> Bool {
        blocking.contains { screen.contains($0) }
            || menuRegex.firstMatch(in: screen, range: NSRange(screen.startIndex..., in: screen)) != nil
    }

    enum Ready { case ready, blocked, timeout }

    /// Espera a CLI mostrar a caixa de entrada com a tela quieta. Exige o marcador da CLI:
    /// "tela parada" sozinha não basta, porque um menu parado também fica quieto e o Enter escolheria uma opção.
    static func waitReady(_ s: TerminalSession, cli: LaunchCLI, timeout: TimeInterval) async -> Ready {
        guard let p = profile(for: cli) else { return .timeout }
        let deadline = Date().addingTimeInterval(timeout)
        var sawBlocking = false
        while Date() < deadline {
            guard s.running else { return .timeout }
            let quiet = s.lastOutputAt.map { Date().timeIntervalSince($0) } ?? 0
            if s.bytesReceived > 0 {
                let screen = s.recentText(lines: 30)
                // Espera o prazo todo: a pessoa pode responder o diálogo enquanto isso.
                // Só a parte de baixo: menus antigos no histórico não bloqueiam.
                sawBlocking = isBlocked(s.recentText(lines: 20))
                let marker = p.ready.contains { screen.contains($0) }
                let busy = p.working.contains { screen.contains($0) }
                if !sawBlocking && !busy && marker && quiet >= 0.8 { return .ready }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return sawBlocking ? .blocked : .timeout
    }

    /// Entrega o prompt e confirma. O hook `UserPromptSubmit` do Claude é a confirmação forte;
    /// nas outras CLIs, o marcador de "trabalhando" na tela depois do Enter.
    /// Último envio em andamento por terminal: entregas ao mesmo agente vão uma por vez.
    /// Sem isso, dois prompts simultâneos (briefing + peep ask) viravam paste1 + paste2 + Enter + Enter.
    private static var tails: [String: Task<DeliveryResult, Never>] = [:]

    static func deliver(_ text: String, to s: TerminalSession, readyTimeout: TimeInterval? = nil) async -> DeliveryResult {
        let previous = tails[s.shortID]
        let task = Task { @MainActor in
            _ = await previous?.value
            return await deliverNow(text, to: s, readyTimeout: readyTimeout)
        }
        tails[s.shortID] = task
        let r = await task.value
        if tails[s.shortID] == task { tails[s.shortID] = nil }
        return r
    }

    private static func deliverNow(_ text: String, to s: TerminalSession, readyTimeout: TimeInterval?) async -> DeliveryResult {
        guard s.running else { return .failed("o terminal está encerrado") }
        // Agente recém-aberto (login, mods, MCPs) pode levar meio minuto para subir. Total fica abaixo
        // dos 60 s do socket: até 40 s de prontidão + 10 s de confirmação.
        let age = s.startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let readyTimeout = readyTimeout ?? (age < 30 ? 40 : 20)
        guard let cli = detectCLI(s) else { return .pureShell }
        switch await waitReady(s, cli: cli, timeout: readyTimeout) {
        case .ready: break
        case .blocked: return .notReady("a CLI está com um diálogo ou menu aberto (confiança na pasta, login, atualização)")
        case .timeout:
            return .notReady(s.running ? "a CLI não mostrou a caixa de entrada em \(Int(readyTimeout)) s" : "o terminal encerrou")
        }
        let since = Date()
        let before = s.bytesReceived
        s.submit(text)
        AgentEventBus.shared.emit(.promptSent, terminal: s.shortID)

        let deadline = Date().addingTimeInterval(10)
        let working = profile(for: cli)?.working ?? []
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if AgentEventBus.shared.recent.contains(where: {
                $0.terminal == s.shortID && $0.kind == .promptConfirmed && $0.date >= since
            }) { return .delivered("hook da CLI") }
            if s.bytesReceived > before, Date().timeIntervalSince(since) > 0.6,
               working.contains(where: { s.recentText(lines: 20).contains($0) }) {
                AgentEventBus.shared.emit(.promptConfirmed, terminal: s.shortID, detail: "tela")
                return .delivered("tela")
            }
        }
        guard s.running else {
            AgentEventBus.shared.emit(.promptFailed, terminal: s.shortID, detail: "terminal encerrou")
            return .failed("o terminal encerrou durante o envio")
        }
        return .unconfirmed
    }
}
