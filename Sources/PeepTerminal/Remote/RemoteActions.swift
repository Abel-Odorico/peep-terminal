import Foundation

/// Ações do app expostas ao celular: tmux, credenciais e snippets.
/// Cada uma faz o mesmo que o botão do Mac, só que no terminal escolhido no celular (e sem puxar o foco do Mac).
/// A senha de uma credencial NUNCA vai para o celular: ela é colada no terminal, no Mac.
@MainActor
extension AppState {
    struct RemoteActionResult { let ok: Bool; let message: String; let id: String? }

    /// Lista o que o celular pode acionar. Sem segredos.
    func remoteActionsCatalog() -> [String: Any] {
        let tmux: [[String: Any]] = [
            ["key": "claude", "label": "Claude com tmux", "hint": "Abre o Claude numa sessão que sobrevive se o app fechar"],
            ["key": "codex", "label": "Codex com tmux", "hint": "Abre o Codex numa sessão que sobrevive se o app fechar"],
            ["key": "terminal", "label": "Terminal com tmux", "hint": "Abre um terminal comum numa sessão persistente"],
            ["key": "clear", "label": "Limpar este terminal", "hint": "Limpa a tela e o histórico do terminal selecionado"],
        ]
        let creds: [[String: Any]] = CredentialStore.load().map { c in
            ["id": c.id.uuidString, "title": c.title, "kind": c.kind.label, "host": c.host, "user": c.user,
             "hasSecret": c.hasSecret, "canConnect": c.connectCommand != nil, "connect": c.connectCommand ?? ""]
        }
        let snips: [[String: Any]] = snippets
            .sorted { a, b in
                if (a.pinned ?? false) != (b.pinned ?? false) { return a.pinned ?? false }
                if (a.uses ?? 0) != (b.uses ?? 0) { return (a.uses ?? 0) > (b.uses ?? 0) }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
            .prefix(300)
            .map { sn in
                ["id": sn.id.uuidString, "title": sn.title, "body": sn.body, "emoji": sn.emoji ?? "", "note": sn.note ?? "",
                 "tags": sn.tags ?? [], "pinned": sn.pinned ?? false,
                 "vars": sn.variables.map { ["name": $0.name, "fallback": $0.fallback] }]
            }
        return ["tmux": ["installed": Tmux.isInstalled, "actions": tmux], "credentials": creds, "snippets": snips]
    }

    /// Executa uma ação pedida pelo celular. `o["id"]` é o terminal escolhido lá.
    func remoteRunAction(_ o: [String: Any]) -> RemoteActionResult {
        func fail(_ m: String) -> RemoteActionResult { RemoteActionResult(ok: false, message: m, id: nil) }
        let type = (o["type"] as? String) ?? ""
        let target = (o["id"] as? String).flatMap { resolve($0, from: nil) }.map { session(for: $0) }

        switch type {
        case "tmux":
            switch (o["name"] as? String) ?? "" {
            case "claude", "codex", "terminal":
                let cli: LaunchCLI = (o["name"] as? String) == "claude" ? .claude : (o["name"] as? String) == "codex" ? .codex : .terminal
                guard let t = quickLaunch(cli) else { return fail("O tmux não está instalado") }
                return RemoteActionResult(ok: true, message: "\(cli.label) aberto em sessão tmux", id: t.shortID)
            case "clear":
                guard let s = target else { return fail("Escolha um terminal") }
                s.clearScreen()
                return RemoteActionResult(ok: true, message: "Terminal limpo", id: nil)
            default: return fail("Ação de tmux desconhecida")
            }

        case "cred":
            guard let s = target else { return fail("Escolha um terminal") }
            guard let cid = (o["cred"] as? String).flatMap(UUID.init(uuidString:)),
                  let c = CredentialStore.load().first(where: { $0.id == cid }) else { return fail("Credencial não encontrada") }
            let msg: String
            switch (o["op"] as? String) ?? "" {
            case "connect": msg = CredentialActions.connect(c, in: s)
            case "password": msg = CredentialActions.pastePassword(c, in: s)
            case "context": msg = CredentialActions.injectContext(c, in: s)
            default: return fail("Ação desconhecida")
            }
            let ok = msg.hasPrefix("Comando") || msg.hasPrefix("Senha enviada") || msg.hasPrefix("Contexto")
            return RemoteActionResult(ok: ok, message: msg, id: nil)

        case "snippet":
            guard let s = target else { return fail("Escolha um terminal") }
            guard let sid = (o["snippet"] as? String).flatMap(UUID.init(uuidString:)),
                  let i = snippets.firstIndex(where: { $0.id == sid }) else { return fail("Snippet não encontrado") }
            let values = (o["values"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
            let enter = (o["enter"] as? Bool) ?? false
            let sn = snippets[i]
            let text = TerminalSession.sanitize(sn.filled(values))
            if enter { s.submit(text) } else { s.sendRaw("\u{1B}[200~" + text + "\u{1B}[201~") }
            snippets[i].uses = (snippets[i].uses ?? 0) + 1
            snippets[i].lastUsed = Date()
            scheduleSave()
            return RemoteActionResult(ok: true, message: enter ? "Executado: \(sn.title)" : "Colado: \(sn.title). Revise e aperte Enter", id: nil)

        default:
            return fail("Ação desconhecida")
        }
    }
}
