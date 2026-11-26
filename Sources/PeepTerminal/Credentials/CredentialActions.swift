import Foundation

/// Ações das credenciais no terminal ativo. Tudo passa por `TerminalSession.sanitize` e nada leva Enter.
@MainActor
enum CredentialActions {
    private static var target: TerminalSession? { AppState.shared.activeSession }
    /// A janela de credenciais cobre o terminal: ela só fecha sozinha quando há um terminal para receber o texto.
    static var hasTarget: Bool { target != nil }

    /// Uma linha só: tira quebras para o shell não executar sozinho.
    private static func oneLine(_ s: String) -> String {
        TerminalSession.sanitize(s).replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\t", with: " ")
    }

    @discardableResult
    static func connect(_ c: TypedCredential, in session: TerminalSession? = nil) -> String {
        guard let s = session ?? target else { return "Nenhum terminal ativo" }
        guard let cmd = c.connectCommand else { return "Este tipo não tem comando de conexão" }
        s.sendRaw(oneLine(cmd)); if session == nil { s.focus() }
        return c.kind == .api ? "Comando colado. Dê Enter e depois use “Colar senha”." : "Comando colado (sem Enter)"
    }

    /// Senha crua, sem bracketed paste: prompts de senha (ssh, mysql) não entendem ESC[200~.
    @discardableResult
    static func pastePassword(_ c: TypedCredential, in session: TerminalSession? = nil) -> String {
        guard let s = session ?? target else { return "Nenhum terminal ativo" }
        guard let p = c.secret, !p.isEmpty else { return "Sem senha salva para esta credencial" }
        s.sendRaw(oneLine(p)); if session == nil { s.focus() }
        return "Senha enviada ao terminal (sem Enter)"
    }

    /// Bloco de várias linhas como colagem (bracketed paste), para o shell não rodar linha a linha.
    @discardableResult
    static func injectContext(_ c: TypedCredential, in session: TerminalSession? = nil) -> String {
        guard let s = session ?? target else { return "Nenhum terminal ativo" }
        s.sendRaw("\u{1B}[200~" + TerminalSession.sanitize(c.contextBlock) + "\u{1B}[201~"); if session == nil { s.focus() }
        return "Contexto colado sem a senha (sem Enter)"
    }
}
