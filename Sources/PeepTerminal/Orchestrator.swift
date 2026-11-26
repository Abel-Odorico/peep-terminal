import Foundation
import PeepCore

@MainActor
enum Orchestrator {
    static var skillText: String {
        if let url = Bundle.module.url(forResource: "peep-orchestration", withExtension: "md", subdirectory: "Resources"),
           let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        return "Use o comando `peep help` para ver como coordenar outros terminais."
    }

    /// Cabeçalho que identifica quem enviou o prompt, para o destinatário poder responder.
    static func decorate(_ text: String, from: TabModel?) -> String {
        guard let f = from else { return "[via peep, origem fora do app (não verificada)]\n\(text)" }
        // Título sem quebras nem aspas: um `peep title` malicioso não forja instruções no cabeçalho.
        let title = String(f.title.unicodeScalars.filter { $0.value >= 0x20 && $0 != "\"" }.prefix(40).map(Character.init))
        return "[via peep, de \(f.shortID) \"\(title)\"; para responder: peep ask \(f.shortID) \"...\"]\n\(text)"
    }

    /// Salva a skill em Application Support para o líder poder ler por caminho.
    static func skillPath() -> String {
        let dir = PeepPathsCompat.supportDirectory.appendingPathComponent("skills", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("peep-orchestration.md")
        try? skillText.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    /// Instala a skill no Claude Code do usuário (~/.claude/skills/peep-orchestration/SKILL.md).
    @discardableResult
    static func installForClaudeCode() -> String {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/skills/peep-orchestration", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try skillText.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            return "Skill instalada em ~/.claude/skills/peep-orchestration"
        } catch {
            return "Não consegui instalar a skill: \(error.localizedDescription)"
        }
    }

    private static var planning = false

    /// ▶ numa nota do canvas: a IA planeja o time e o preview (PlanPreview) monta. Com o time da nota
    /// já rodando, vira 🔄 re-orquestrar: o planner só propõe o que falta.
    static func launch(note: CanvasNode, state: AppState) {
        guard !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state.flash("Escreva um briefing na nota antes de acionar ▶"); return
        }
        guard note.cli != .terminal else {
            state.flash("Escolha uma CLI de IA para o líder: um shell puro não recebe briefing"); return
        }
        guard !planning else { state.flash("O planner ainda está trabalhando…"); return }
        let wsID = state.workspaces.first { $0.nodes.contains { $0.id == note.id } }?.id ?? state.selectedWorkspaceID
        let team = state.workspaces.first { $0.id == wsID }?.tabs.filter { $0.teamNoteID == note.id } ?? []
        let running = team.filter { $0.kind == .terminal && state.sessions[$0.id]?.running == true }
        let leader = running.first { $0.teamLeader == true } ?? running.first { $0.teamLeader == nil && $0.emoji == "🎼" }
        // Re-orquestra só se o líder segue vivo; senão, monta um time novo.
        let current = leader == nil ? [] : running + team.filter { $0.kind == .web }
        planning = true
        state.flash(leader == nil ? "Planejando o time…" : "Planejando o que falta no time…")
        Task { @MainActor in
            defer { planning = false }
            do {
                let plan = try await Planner.plan(note: note, current: current, settings: state.settings)
                if leader != nil && plan.agents.isEmpty && plan.resources.isEmpty {
                    state.flash("Nada a acrescentar ao time. \(plan.rationale)"); return
                }
                state.statusMessage = nil
                state.planDraft = PlanDraft(noteID: note.id, workspaceID: wsID, plan: plan,
                                            reorchestrate: leader != nil, leaderTabID: leader?.id)
            } catch {
                state.flash("Planner: \(error.localizedDescription)")
            }
        }
    }
}

enum PeepPathsCompat { static var supportDirectory: URL { PeepPaths.supportDirectory } }
