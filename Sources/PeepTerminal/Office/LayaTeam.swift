import AppKit
import Foundation

/// Time real do projeto Laya Lab: um líder (Recepção) e três agentes Claude abertos na pasta do projeto,
/// ligados por cabos no canvas, com o briefing entregue ao líder. Aparecem na hora no Peep Office.
@MainActor
enum LayaTeam {
    static var projectFolder: String {
        let p = "/Volumes/Ktn512_Abel/AI-Projects/01_Meus-Projetos/Laya"
        return FileManager.default.fileExists(atPath: p) ? p : NSHomeDirectory()
    }

    private static let objective = """
    Laya Lab: montar uma página de apresentação do projeto, trabalhando em equipe.
    1) Analista: leia o README de cada pasta em repos/ (laya, humanizer, skills/skills/productivity/grill-me, scroll-craft, VoiceStudio, rea) e escreva resumo.md com 3 linhas por recurso.
    2) Redator: com base em resumo.md, escreva texto.md (título, subtítulo e um parágrafo por recurso) em português, seguindo repos/humanizer/SKILL.md para soar natural.
    3) Construtor: com base em texto.md, crie site/index.html (uma página única, self-contained, bonita e legível em celular), inspirada no estilo de repos/scroll-craft.
    4) Líder: classifique cada etapa com `python3 router/route.py "<tarefa>"`, coordene, confira o resultado e entregue RELATORIO.md dizendo quem fez o quê.
    Leia AGENTS.md e README.md da pasta antes de começar. Não instale nada nem apague arquivos.
    """

    static func launch(state: AppState) {
        let cwd = projectFolder
        var ws = Workspace(name: "Laya Lab")
        ws.mode = .canvas
        let note = CanvasNode(kind: .note, x: 40, y: 40, w: 320, h: 240, text: objective, colorHex: ADL.gold)
        ws.nodes = [note]
        state.workspaces.append(ws)
        state.selectedWorkspaceID = ws.id
        let wsID = ws.id

        let roster: [(name: String, role: String, color: UInt32, leader: Bool)] = [
            ("Líder", "Recepção: classifica com o roteador do Laya, coordena e entrega o relatório", ADL.terracotta, true),
            ("Analista", "Lê os repositórios e resume cada recurso (REA)", ADL.teal, false),
            ("Redator", "Escreve o texto e o humaniza (Humanizer)", ADL.olive, false),
            ("Construtor", "Monta a página web (ScrollCraft)", ADL.gold, false),
        ]
        var tabs: [TabModel] = []
        for r in roster {
            let t = state.newTab(cli: .claude, title: r.name, cwd: cwd, in: wsID)
            state.updateTab(t.id) {
                $0.role = r.role; $0.teamNoteID = note.id; $0.colorHex = r.color
                if r.leader { $0.emoji = "🎼"; $0.teamLeader = true }
            }
            if let tab = state.tab(t.id) { tabs.append(tab) }
        }
        let leader = tabs[0]
        state.mutateWorkspace(wsID) { w in
            for t in tabs { if let i = w.nodes.firstIndex(where: { $0.tabID == t.id }) { w.nodes[i].colorHex = t.colorHex } }
            if let ln = w.nodes.first(where: { $0.tabID == leader.id }) { w.cables.append(Cable(from: note.id, to: ln.id)) }
        }
        for t in tabs.dropFirst() { _ = state.connect(leader.id, t.id) }
        for t in tabs { _ = state.session(for: t) }
        state.showOffice = true

        let members = tabs.dropFirst().map { "- \($0.title) (id \($0.shortID)): \($0.role ?? "")" }.joined(separator: "\n")
        let prompt = """
        Você é o líder (\(leader.title), id \(leader.shortID)) de um time no Peep Terminal. Leia antes as instruções de orquestração em \(Orchestrator.skillPath()).

        OBJETIVO:
        \(objective)

        TIME (já aberto e ligado a você por cabo):
        \(members)

        Como trabalhar: delegue com `peep ask <id> "..."`, disparando de uma vez as tarefas independentes. Retorno 0 quer dizer "prompt recebido", não "trabalho feito": acompanhe com `peep read <id>`. Confira o trabalho de cada membro antes de concluir.
        """
        state.flash("Time Laya Lab aberto: 4 agentes Claude. Entregando o briefing ao líder…")
        lastBriefing[leader.shortID] = prompt
        deliverBriefing(state: state, leader: leader)
    }

    /// Briefing guardado por id curto do líder, para poder reenviar.
    static var lastBriefing: [String: String] = [:]

    /// Entrega (ou reenvia) o briefing; se falhar, mostra um aviso que não some sozinho.
    static func deliverBriefing(state: AppState, leader: TabModel) {
        guard let prompt = lastBriefing[leader.shortID] else {
            state.flash("Sem briefing guardado para \(leader.displayTitle)."); return
        }
        let session = state.session(for: leader)
        Task { @MainActor in
            let r = await Readiness.deliver(prompt, to: session, readyTimeout: 60)
            if r.ok { state.flash("Líder: \(r.message)"); return }
            let a = NSAlert()
            a.messageText = "O briefing não chegou ao líder"
            a.informativeText = "\(r.message)\n\nAbra o terminal do líder e veja se há um pedido de confirmação ou login pendente; depois reenvie."
            a.addButton(withTitle: "Reenviar")
            a.addButton(withTitle: "Fechar")
            if a.runModal() == .alertFirstButtonReturn { deliverBriefing(state: state, leader: leader) }
        }
    }
}
