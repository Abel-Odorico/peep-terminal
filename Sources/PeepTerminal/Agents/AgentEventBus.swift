import Foundation
import PeepCore

/// Algo que aconteceu com um agente. É a base do Peep Office e dos pulsos nos cabos.
struct AgentEvent: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case terminalStarted, terminalEnded
        case promptSent, promptConfirmed, promptFailed
        case delegated, contextRead           // peer = o outro terminal
        case toolUse                          // detail = nome da ferramenta (hook da CLI)
        case responseCompleted                // hook Stop da CLI
        case screenActive, screenQuiet        // heurística pela saída do PTY (estimada)
        case missionCreated, missionFailed    // peep spawn (detail = id da missão)
        case permissionRequested, permissionResolved   // hook PermissionRequest (detail = ferramenta)
    }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var terminal: String       // id curto
    var peer: String? = nil
    var detail: String? = nil

    var info: PeepEventInfo {
        PeepEventInfo(date: date, kind: kind.rawValue, terminal: terminal, peer: peer, detail: detail)
    }
}

/// Barramento único de eventos: histórico em memória com teto + log JSONL em Application Support.
@MainActor
final class AgentEventBus: ObservableObject {
    static let shared = AgentEventBus()

    @Published private(set) var recent: [AgentEvent] = []
    private let maxRecent = 2000
    private let maxLogBytes = 5 * 1024 * 1024
    private let logURL = PeepPaths.supportDirectory.appendingPathComponent("events.jsonl")
    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e
    }()

    func emit(_ kind: AgentEvent.Kind, terminal: String, peer: String? = nil, detail: String? = nil) {
        let ev = AgentEvent(kind: kind, terminal: terminal, peer: peer, detail: detail)
        recent.append(ev)
        if recent.count > maxRecent { recent.removeFirst(recent.count - maxRecent) }
        append(ev)
        AlertCenter.shared.handle(ev)
    }

    func events(for terminal: String? = nil, limit: Int) -> [AgentEvent] {
        let list = terminal.map { t in recent.filter { $0.terminal == t || $0.peer == t } } ?? recent
        return Array(list.suffix(max(1, limit)))
    }

    /// Espera um evento de `kind` do terminal depois de `since`. Retorna nil no tempo esgotado.
    func wait(for kinds: Set<AgentEvent.Kind>, terminal: String, since: Date, timeout: TimeInterval) async -> AgentEvent? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = recent.last(where: { $0.terminal == terminal && kinds.contains($0.kind) && $0.date >= since }) {
                return hit
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return nil
    }

    /// Disco numa fila serial: o log não pesa na thread principal a cada evento de tela.
    private let io = DispatchQueue(label: "peep.events.log", qos: .utility)

    private func append(_ ev: AgentEvent) {
        guard var line = try? encoder.encode(ev) else { return }
        line.append(10)
        let logURL = logURL, maxLogBytes = maxLogBytes
        io.async { Self.write(line, to: logURL, max: maxLogBytes) }
    }

    nonisolated private static func write(_ line: Data, to logURL: URL, max maxLogBytes: Int) {
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > maxLogBytes {
            // Rotação simples: guarda só o arquivo anterior.
            let old = logURL.deletingPathExtension().appendingPathExtension("1.jsonl")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: logURL, to: old)
        }
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: logURL) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: line)
    }
}
