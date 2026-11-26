import Foundation

/// Projeção do barramento de eventos em "salas": uma por terminal, com estado estimado e histórico.
/// O Office só observa: nunca inicia, encerra ou digita em agentes.
struct OfficeRoom: Identifiable {
    enum Status: Equatable {
        case offline, idle, received, working, tool(String), responded, needsApproval(String)

        var label: String {
            switch self {
            case .offline: "Encerrado"
            case .idle: "Ocioso"
            case .received: "Recebeu tarefa"
            case .working: "Trabalhando"
            case .tool(let t): "Usando \(t)"
            case .responded: "Respondeu"
            case .needsApproval(let t): "Pede aprovação: \(t)"
            }
        }
        var symbol: String {
            switch self {
            case .offline: "moon.zzz"
            case .idle: "cup.and.saucer"
            case .received: "tray.and.arrow.down"
            case .working: "keyboard"
            case .tool: "hammer"
            case .responded: "checkmark.bubble"
            case .needsApproval: "hand.raised"
            }
        }
        var isBusy: Bool { switch self { case .working, .tool, .received: true; default: false } }
    }

    let id: UUID
    let tab: TabModel
    let workspace: String
    let workspaceID: UUID
    let status: Status
    let since: Date?
    let recent: [AgentEvent]
    let tools: Int
    let delegations: Int
}

@MainActor
enum OfficeStore {
    static func rooms(state: AppState, bus: AgentEventBus, allWorkspaces: Bool) -> [OfficeRoom] {
        let workspaces = allWorkspaces ? state.workspaces : state.workspaces.filter { $0.id == state.selectedWorkspaceID }
        return workspaces.flatMap { ws in
            ws.tabs.filter { $0.kind == .terminal }.map { t in
                let evs = bus.recent.filter { $0.terminal == t.shortID }
                let running = state.sessions[t.id]?.running == true
                var (status, since) = derive(evs, running: running)
                if running, let p = PermissionCenter.shared.pending(for: t.shortID).first {
                    status = .needsApproval(p.tool); since = p.date
                }
                return OfficeRoom(id: t.id, tab: t, workspace: ws.name, workspaceID: ws.id, status: status, since: since,
                                  recent: Array(bus.recent.filter { $0.terminal == t.shortID || $0.peer == t.shortID }.suffix(6).reversed()),
                                  tools: evs.filter { $0.kind == .toolUse }.count,
                                  delegations: evs.filter { $0.kind == .delegated }.count)
            }
        }
    }

    /// Estado pelo último evento que importa. Atividade de tela é estimativa; ferramenta vem do hook da CLI.
    static func derive(_ evs: [AgentEvent], running: Bool) -> (OfficeRoom.Status, Date?) {
        guard running else { return (.offline, evs.last { $0.kind == .terminalEnded }?.date) }
        let now = Date()
        for e in evs.reversed() {
            switch e.kind {
            case .toolUse where now.timeIntervalSince(e.date) < 20: return (.tool(e.detail ?? "ferramenta"), e.date)
            case .responseCompleted: return (.responded, e.date)
            case .screenActive: return (.working, e.date)
            case .promptConfirmed, .promptSent, .missionCreated: return (.received, e.date)
            case .screenQuiet:
                // Tela quieta logo depois de responder: continua "Respondeu" até chegar tarefa ou atividade nova.
                if let done = evs.last(where: { $0.kind == .responseCompleted }),
                   !evs.contains(where: { [.promptConfirmed, .promptSent, .screenActive].contains($0.kind) && $0.date > done.date }) {
                    return (.responded, done.date)
                }
                return (.idle, e.date)
            case .terminalStarted: return (.idle, e.date)
            case .terminalEnded: return (.offline, e.date)
            default: continue
            }
        }
        return (.idle, nil)
    }

    /// Frase curta para o histórico.
    static func describe(_ e: AgentEvent, names: [String: String]) -> (icon: String, text: String) {
        let me = names[e.terminal] ?? e.terminal
        let peer = e.peer.map { names[$0] ?? $0 } ?? ""
        switch e.kind {
        case .terminalStarted: return ("power", "\(me) iniciou\(e.detail.map { " (\($0))" } ?? "")")
        case .terminalEnded: return ("power.dotted", "\(me) encerrou")
        case .promptSent: return ("paperplane", "Texto e Enter enviados a \(me)")
        case .promptConfirmed: return ("checkmark.seal", "\(me) confirmou o recebimento\(e.detail == "hook" ? " (CLI)" : "")")
        case .promptFailed: return ("exclamationmark.triangle", "Envio a \(me) falhou")
        case .delegated: return ("arrow.right.circle", "\(me) delegou a \(peer)")
        case .contextRead: return ("eye", "\(me) leu a tela de \(peer)")
        case .toolUse: return ("hammer", "\(me) usou \(e.detail ?? "uma ferramenta")")
        case .responseCompleted: return ("checkmark.bubble", "\(me) concluiu a resposta")
        case .screenActive: return ("waveform", "Atividade na tela de \(me) (estimada)")
        case .screenQuiet: return ("pause.circle", "Tela de \(me) quieta (estimada)")
        case .missionCreated: return ("flag", "Missão \(e.detail ?? "") criada para \(me)")
        case .missionFailed: return ("flag.slash", "Missão \(e.detail ?? "") falhou em \(me)")
        case .permissionRequested: return ("hand.raised", "\(me) pede aprovação: \(e.detail ?? "ferramenta")")
        case .permissionResolved: return ("hand.thumbsup", "\(me): \(e.detail ?? "decidido")")
        }
    }
}
