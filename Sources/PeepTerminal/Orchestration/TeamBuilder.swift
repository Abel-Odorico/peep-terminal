import Foundation

/// Monta o time do plano no workspace da nota: tabs, cores, cabos, navegadores e o briefing do líder.
@MainActor
enum TeamBuilder {
    /// Cores ADL distintas, uma por agente (o líder fica com a terracota).
    static let palette: [UInt32] = [ADL.terracotta, ADL.gold, ADL.olive, ADL.sand, ADL.teal, ADL.burgundy, 0x9FB0C8]

    static func build(_ draft: PlanDraft, answers: [String], autoModel: Bool, state: AppState) {
        guard let ws = state.workspaces.first(where: { $0.id == draft.workspaceID }),
              let note = ws.nodes.first(where: { $0.id == draft.noteID }) else {
            state.flash("A nota do time não existe mais"); return
        }
        let wsID = ws.id
        let existing = ws.tabs.filter { $0.teamNoteID == note.id }
        var free = palette.filter { c in !existing.contains { $0.colorHex == c } }
        let cwd = folder(linkedTo: note, in: ws)
        // Líder resolvido antes de criar qualquer tab: sem ele, nada é montado (sem agentes órfãos).
        if draft.reorchestrate {
            guard let id = draft.leaderTabID, state.tab(id) != nil, state.sessions[id]?.running == true else {
                state.flash("O líder do time não está mais rodando: nada foi montado. Acione ▶ de novo"); return
            }
        } else if !draft.plan.agents.contains(where: \.leader) {
            state.flash("Plano sem líder: nada foi montado"); return
        }

        // Agentes
        var created: [(agent: TeamPlan.Agent, tab: TabModel)] = []
        for a in draft.plan.agents {
            let cli = a.launchCLI == .terminal ? .claude : a.launchCLI
            let color = free.isEmpty ? palette[created.count % palette.count] : free.removeFirst()
            let t = state.newTab(cli: cli, title: a.name, cwd: cwd, in: wsID)
            let model = autoModel ? state.settings.tierModel(cli: cli, tier: a.tier) : ""
            state.updateTab(t.id) {
                $0.role = a.role.isEmpty ? nil : a.role
                $0.teamNoteID = note.id
                $0.launchMode = a.skipApprovals ? .skipPermissions : a.launchMode
                $0.model = model.isEmpty ? nil : model
                $0.colorHex = a.leader ? ADL.terracotta : color
                if a.leader { $0.emoji = "🎼"; $0.teamLeader = true }
            }
            if let tab = state.tab(t.id) { created.append((a, tab)) }
        }
        // Nó do canvas nasce com a cor antiga: sincroniza.
        state.mutateWorkspace(wsID) { w in
            for c in created { if let i = w.nodes.firstIndex(where: { $0.tabID == c.tab.id }) { w.nodes[i].colorHex = c.tab.colorHex } }
        }

        let leaderID = draft.reorchestrate ? draft.leaderTabID : created.first { $0.agent.leader }?.tab.id
        guard let leaderID, let leader = state.tab(leaderID) else {
            state.flash("Plano sem líder: nada foi montado"); return
        }

        // Cabos: nota → líder, líder → cada membro novo.
        if !draft.reorchestrate {
            state.mutateWorkspace(wsID) { w in
                guard let ln = w.nodes.first(where: { $0.tabID == leaderID }) else { return }
                if !w.cables.contains(where: { $0.from == note.id && $0.to == ln.id }) {
                    w.cables.append(Cable(from: note.id, to: ln.id))
                }
            }
        }
        for c in created where c.tab.id != leaderID { state.connect(leaderID, c.tab.id) }

        // Navegadores, ligados aos agentes de `connectTo` (novos ou já existentes).
        let team = existing + created.map(\.tab)
        var browsers = 0
        for r in draft.plan.resources {
            let url = normalized(r.url)
            // Navegador já aberto com a URL: reaproveita, mas liga os cabos do time novo mesmo assim.
            var web = state.workspaces.first(where: { $0.id == wsID })?.tabs.first(where: { $0.kind == .web && $0.url == url })
            if web == nil {
                if state.selectedWorkspaceID != wsID { state.selectedWorkspaceID = wsID }
                state.openWeb(url)
                web = state.workspaces.first(where: { $0.id == wsID })?.tabs.last(where: { $0.kind == .web })
                browsers += 1
            }
            guard let web else { continue }
            state.updateTab(web.id) { $0.teamNoteID = note.id }
            for name in r.connectTo {
                if let t = team.first(where: { $0.kind == .terminal && $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
                    state.connect(web.id, t.id)
                }
            }
        }

        // Sobe os membros já, para o líder poder delegar assim que ler o briefing.
        for c in created { _ = state.session(for: c.tab) }

        let members = created.filter { $0.tab.id != leaderID }
        let prompt = draft.reorchestrate
            ? update(note: note, members: members, answers: answers, questions: draft.plan.questions)
            : briefing(note: note, leader: leader, members: members, answers: answers, questions: draft.plan.questions)
        let summary = "\(created.count) agente(s)" + (browsers > 0 ? " e \(browsers) navegador(es)" : "")
        if draft.reorchestrate && members.isEmpty && browsers == 0 {
            state.flash("Nada novo para montar"); return
        }
        state.flash("Time montado: \(summary). Entregando o briefing ao líder…")
        let session = state.session(for: leader)
        Task { @MainActor in
            let r = await Readiness.deliver(prompt, to: session, readyTimeout: 45)
            state.flash("\(summary) · líder \(leader.title): \(r.message)")
        }
    }

    // MARK: Textos

    private static func line(_ t: TabModel, _ a: TeamPlan.Agent) -> String {
        "- \(t.title) (id \(t.shortID), \(t.cli.label)): \(a.role)\(a.task.isEmpty ? "" : " — tarefa: \(a.task)")"
    }

    private static func qa(_ questions: [String], _ answers: [String]) -> String {
        let pairs = questions.enumerated().compactMap { i, q -> String? in
            let a = i < answers.count ? answers[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return a.isEmpty ? nil : "- \(q)\n  R: \(a)"
        }
        return pairs.isEmpty ? "" : "\n\nRESPOSTAS DO USUÁRIO:\n" + pairs.joined(separator: "\n")
    }

    static func briefing(note: CanvasNode, leader: TabModel, members: [(agent: TeamPlan.Agent, tab: TabModel)],
                         answers: [String], questions: [String]) -> String {
        let team = members.isEmpty ? "Você trabalha sozinho: não há membros para delegar."
            : "TIME (já aberto e ligado a você por cabo):\n" + members.map { line($0.tab, $0.agent) }.joined(separator: "\n")
        return """
        Você é o líder (\(leader.title), id \(leader.shortID)) de um time no Peep Terminal. Leia antes as instruções \
        de orquestração em \(Orchestrator.skillPath()).

        OBJETIVO:
        \(note.text)

        \(team)\(qa(questions, answers))

        Como trabalhar: delegue com `peep ask <id> "..."` (ou `peep task send <chave> <id> "..." [dep]` para tarefas \
        com dependência), disparando de uma vez todas as tarefas independentes (não espere uma acabar para mandar a outra). \
        Retorno 0 quer dizer "prompt recebido", não "trabalho feito": acompanhe com `peep check <id>` (lê o transcript real \
        limpo). Integre os resultados e confira o trabalho de cada membro antes de concluir.
        """
    }

    static func update(note: CanvasNode, members: [(agent: TeamPlan.Agent, tab: TabModel)],
                       answers: [String], questions: [String]) -> String {
        let list = members.isEmpty ? "Nenhum agente novo; só recursos (navegador) foram adicionados."
            : members.map { line($0.tab, $0.agent) }.joined(separator: "\n")
        return """
        Re-orquestração do time: novos membros, já abertos e ligados a você por cabo.
        \(list)\(qa(questions, answers))

        OBJETIVO (da nota, para o caso de você ter reiniciado):
        \(note.text)

        Delegue a eles com `peep ask <id> "..."` o que ainda falta do objetivo, disparando as tarefas independentes \
        de uma vez.
        """
    }

    // MARK: Apoio

    /// Pasta ligada por cabo à nota vira o cwd dos agentes.
    private static func folder(linkedTo note: CanvasNode, in ws: Workspace) -> String? {
        let ids = ws.cables.compactMap { $0.from == note.id ? $0.to : ($0.to == note.id ? $0.from : nil) }
        guard let raw = ws.nodes.first(where: { ids.contains($0.id) && $0.kind == .folder })?.text, !raw.isEmpty else { return nil }
        let path = (raw as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue ? path : nil
    }

    private static func normalized(_ url: String) -> String {
        let u = url.trimmingCharacters(in: .whitespaces)
        let full = u.contains("://") ? u : "https://" + u
        // Plano da IA pode vir de nota adulterada: só web, nunca file:// ou outros esquemas.
        let scheme = URL(string: full)?.scheme?.lowercased()
        return scheme == "http" || scheme == "https" ? full : "about:blank"
    }
}
