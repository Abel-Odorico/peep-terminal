import Foundation
import PeepCore

/// Simulação de um time para ver o Peep Office funcionando sem IA e sem custo.
/// Cria um workspace com três terminais comuns (shells), mostra falas de agente na tela deles
/// e emite os mesmos eventos que um time real gera: o Office, os cabos e o histórico reagem de verdade.
/// No fim grava pesquisa.md, revisao.md e RELATORIO.md numa pasta de simulações.
@MainActor
enum DemoSimulator {
    private(set) static var running = false

    static var folderRoot: URL { PeepPaths.supportDirectory.appendingPathComponent("simulacoes", isDirectory: true) }

    static func start(state: AppState) {
        guard !running else { state.flash("A simulação já está rodando"); return }
        running = true

        let stamp = DateFormatter(); stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dir = folderRoot.appendingPathComponent(stamp.string(from: Date()), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Time: líder + dois membros, no canvas, ligados à nota de briefing.
        var ws = Workspace(name: "Simulação")
        ws.mode = .canvas
        let note = CanvasNode(kind: .note, x: 40, y: 40, w: 300, h: 190,
                              text: "SIMULAÇÃO · Briefing: pesquisar 3 vantagens de orquestrar agentes, revisar o texto e entregar um relatório.",
                              colorHex: ADL.gold)
        func agent(_ title: String, _ role: String, _ color: UInt32, leader: Bool = false) -> TabModel {
            var t = TabModel(title: title)
            t.cli = .terminal; t.cwd = dir.path; t.role = role; t.colorHex = color
            t.teamNoteID = note.id
            if leader { t.emoji = "🎼"; t.teamLeader = true }
            return t
        }
        let lider = agent("Líder", "Coordena e escreve o relatório", ADL.terracotta, leader: true)
        let pesq = agent("Pesquisador", "Pesquisa e rascunha", ADL.teal)
        let rev = agent("Revisor", "Revisa e aponta ajustes", ADL.olive)
        ws.tabs = [lider, pesq, rev]
        ws.selectedTab = lider.id
        ws.nodes = [note,
                    CanvasNode(kind: .tab, tabID: lider.id, x: 380, y: 40, w: 520, h: 320, colorHex: lider.colorHex),
                    CanvasNode(kind: .tab, tabID: pesq.id, x: 960, y: 40, w: 520, h: 320, colorHex: pesq.colorHex),
                    CanvasNode(kind: .tab, tabID: rev.id, x: 960, y: 420, w: 520, h: 320, colorHex: rev.colorHex)]
        let ln = ws.nodes[1].id
        ws.cables = [Cable(from: note.id, to: ln), Cable(from: ln, to: ws.nodes[2].id), Cable(from: ln, to: ws.nodes[3].id)]
        ws.zoom = 0.7
        state.workspaces.append(ws)
        state.selectedWorkspaceID = ws.id
        state.scheduleSave()

        let L = state.session(for: lider), P = state.session(for: pesq), R = state.session(for: rev)
        let bus = AgentEventBus.shared
        let (l, p, r) = (lider.shortID, pesq.shortID, rev.shortID)
        let wsID = ws.id

        func say(_ s: TerminalSession, _ who: String, _ text: String) {
            s.display("\n\u{1B}[38;5;179m[simulação] \(who)\u{1B}[0m \(text)\n")
        }
        func write(_ name: String, _ body: String) { try? body.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }

        // Roteiro (segundos desde o início) → ação. ~30 s para dar tempo de olhar.
        let script: [(Double, () -> Void)] = [
            (1.5, { bus.emit(.promptConfirmed, terminal: l, detail: "simulação"); bus.emit(.screenActive, terminal: l)
                    say(L, "Líder:", "Recebi o briefing. Vou dividir o trabalho entre o Pesquisador e o Revisor.") }),
            (4, { bus.emit(.toolUse, terminal: l, detail: "Bash (peep list)"); say(L, "Líder:", "$ peep list  →  Pesquisador, Revisor") }),
            (6.5, { bus.emit(.delegated, terminal: l, peer: p); bus.emit(.promptConfirmed, terminal: p, detail: "simulação")
                    bus.emit(.screenActive, terminal: p)
                    say(L, "Líder:", "$ peep ask Pesquisador \"Liste 3 vantagens de orquestrar agentes\"")
                    say(P, "Pesquisador:", "Tarefa recebida do Líder. Pesquisando…") }),
            (9, { bus.emit(.delegated, terminal: l, peer: r); bus.emit(.promptConfirmed, terminal: r, detail: "simulação")
                  bus.emit(.screenActive, terminal: r)
                  say(L, "Líder:", "$ peep ask Revisor \"Revise o texto do Pesquisador quando ele terminar\"")
                  say(R, "Revisor:", "Combinado. Aguardando o rascunho.") }),
            (11, { bus.emit(.toolUse, terminal: p, detail: "WebSearch"); say(P, "Pesquisador:", "Buscando referências…") }),
            (14, { bus.emit(.contextRead, terminal: l, peer: p); say(L, "Líder:", "$ peep check Pesquisador  →  ainda trabalhando") }),
            (16.5, { bus.emit(.toolUse, terminal: p, detail: "Write")
                     write("pesquisa.md", "# Vantagens de orquestrar agentes\n\n1. Paralelismo: tarefas independentes andam ao mesmo tempo.\n2. Foco: cada agente tem contexto e papel próprios.\n3. Visibilidade: o Office mostra quem faz o quê, ao vivo.\n")
                     say(P, "Pesquisador:", "Escrevi pesquisa.md. PEEP_DONE") }),
            (18, { bus.emit(.responseCompleted, terminal: p); bus.emit(.screenQuiet, terminal: p)
                   bus.emit(.contextRead, terminal: r, peer: p); bus.emit(.toolUse, terminal: r, detail: "Read")
                   say(R, "Revisor:", "Lendo pesquisa.md…") }),
            (21, { bus.emit(.toolUse, terminal: r, detail: "Edit")
                   write("revisao.md", "# Revisão\n\n- Texto claro e curto. Sugestão: citar o custo de coordenação (mais agentes nem sempre é mais rápido).\n")
                   say(R, "Revisor:", "Revisão em revisao.md. PEEP_DONE") }),
            (23, { bus.emit(.responseCompleted, terminal: r); bus.emit(.screenQuiet, terminal: r)
                   bus.emit(.contextRead, terminal: l, peer: p); bus.emit(.contextRead, terminal: l, peer: r)
                   say(L, "Líder:", "Os dois terminaram. Juntando tudo no relatório…") }),
            (26, { bus.emit(.toolUse, terminal: l, detail: "Write")
                   let names = "Líder (\(l)), Pesquisador (\(p)), Revisor (\(r))"
                   write("RELATORIO.md", """
                   # Relatório (simulação)

                   **Objetivo:** pesquisar 3 vantagens de orquestrar agentes, revisar e entregar.
                   **Time:** \(names)

                   ## Quem fez o quê
                   - Pesquisador: escreveu `pesquisa.md`.
                   - Revisor: revisou e deixou sugestões em `revisao.md`.
                   - Líder: delegou, acompanhou com `peep check` e escreveu este relatório.

                   ## Resultado
                   1. Paralelismo  2. Foco por agente  3. Visibilidade ao vivo
                   Ajuste do revisor: citar o custo de coordenação.

                   > Gerado pela simulação do Peep Office: nenhum modelo de IA foi usado.
                   """)
                   state.mutateWorkspace(wsID) { w in
                       if let i = w.nodes.firstIndex(where: { $0.id == note.id }) { w.nodes[i].text = "SIMULAÇÃO · Relatório pronto: RELATORIO.md" }
                   }
                   say(L, "Líder:", "RELATORIO.md pronto. Fim da simulação.") }),
            (28, { bus.emit(.responseCompleted, terminal: l); bus.emit(.screenQuiet, terminal: l)
                   running = false
                   state.flash("Simulação concluída: relatório na seção Relatórios do Office") }),
        ]
        let t0 = Date()
        Task { @MainActor in
            for (at, step) in script {
                let wait = at - Date().timeIntervalSince(t0)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                // Fechou o workspace no meio: para sem erro.
                guard state.workspaces.contains(where: { $0.id == wsID }) else { running = false; return }
                step()
            }
        }
    }
}
