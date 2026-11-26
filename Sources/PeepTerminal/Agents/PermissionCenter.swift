import Foundation

/// Pedidos de permissão do Claude Code que chegam pelo hook `PermissionRequest`.
/// O terminal continua mostrando o diálogo normal; quem responder primeiro vale (aqui ou lá).
@MainActor
final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()

    enum Decision: String { case allow, deny, terminal }

    struct Request: Identifiable, Equatable {
        let id: String
        let terminal: String       // id curto do terminal
        let tool: String
        let preview: String
        let date: Date
        var decision: Decision?
    }

    @Published private(set) var requests: [Request] = []
    /// Pedidos esperando resposta (o hook some sozinho depois do prazo).
    static let lifetime: TimeInterval = 330

    var pending: [Request] {
        let now = Date()
        return requests.filter { $0.decision == nil && now.timeIntervalSince($0.date) < Self.lifetime }
    }
    func pending(for terminal: String) -> [Request] { pending.filter { $0.terminal == terminal } }

    /// `quiet`: pedido que o modo Automático vai aprovar na hora; não gera o evento de "pede aprovação" (nem alerta).
    func register(terminal: String, tool: String, preview: String, quiet: Bool = false) -> String {
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        requests.append(Request(id: id, terminal: terminal, tool: tool, preview: preview, date: Date()))
        if requests.count > 60 { requests.removeFirst(requests.count - 60) }
        if !quiet { AgentEventBus.shared.emit(.permissionRequested, terminal: terminal, detail: tool) }
        return id
    }

    func decide(_ id: String, _ d: Decision) {
        guard let i = requests.firstIndex(where: { $0.id == id }), requests[i].decision == nil else { return }
        requests[i].decision = d
        AgentEventBus.shared.emit(.permissionResolved, terminal: requests[i].terminal,
                                  detail: "\(requests[i].tool): \(d == .allow ? "aprovado" : d == .deny ? "negado" : "no terminal")")
    }

    /// Espera a decisão por até `timeout` s. nil = ainda pendente.
    func wait(_ id: String, timeout: TimeInterval) async -> Decision? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let r = requests.first(where: { $0.id == id }) else { return .terminal }
            if let d = r.decision { return d }
            if Date().timeIntervalSince(r.date) >= Self.lifetime { return .terminal }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    /// O agente avançou sozinho (respondeu no terminal): o pedido deixa de estar pendente.
    func resolveFor(terminal: String, olderThan age: TimeInterval = 0, as d: Decision = .terminal) {
        let now = Date()
        for r in pending(for: terminal) where now.timeIntervalSince(r.date) >= age { decide(r.id, d) }
    }

    /// Texto curto do que o agente quer fazer, para o cartão.
    static func preview(tool: String, input: [String: Any]) -> String {
        func s(_ k: String) -> String? { input[k] as? String }
        let raw: String
        switch tool {
        case "Bash": raw = s("command") ?? ""
        case "Write", "Edit", "MultiEdit", "NotebookEdit", "Read": raw = s("file_path") ?? s("notebook_path") ?? ""
        case "WebFetch": raw = s("url") ?? ""
        case "WebSearch": raw = s("query") ?? ""
        default:
            if let d = try? JSONSerialization.data(withJSONObject: input), let t = String(data: d, encoding: .utf8) { raw = t } else { raw = "" }
        }
        let flat = raw.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 300 ? String(flat.prefix(300)) + "…" : flat
    }
}
