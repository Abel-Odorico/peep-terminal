import Foundation
import PeepCore

/// Quadro de tarefas com dependência para orquestração de agentes (`peep task`).
/// Pertence à sessão atual do app; idempotente por chave.
@MainActor
final class TaskBoard {
    enum Status: String {
        case waitingDependency = "aguardando dependência"
        case dispatched = "enviada"
        case reported = "reportada"
        case accepted = "aceita"
        case failed = "falhou"
    }

    struct Item {
        let key: String
        let uuid: String
        let target: String
        let targetTitle: String
        let creator: String?
        let prompt: String
        let dependsOn: String?
        var status: Status
        var report: String?
        var deliveryNote: String?
        var updatedAt: Date
    }

    private(set) var items: [String: Item] = [:]

    func find(_ keyOrUUID: String) -> Item? {
        if let direct = items[keyOrUUID] { return direct }
        let low = keyOrUUID.lowercased()
        return items.values.first { $0.uuid.lowercased() == low || $0.key.lowercased() == low }
    }

    func handle(_ args: [String], from fromTab: TabModel?, state: AppState) async -> PeepResponse {
        guard let sub = args.first else {
            return .fail(.badRequest, "uso: peep task send|status|report|accept …")
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "send":
            // peep task send <chave> <alvo> "<prompt>" [dep]
            guard rest.count >= 3 else {
                return .fail(.badRequest, "uso: peep task send <chave> <alvo> \"<prompt>\" [dependencia]")
            }
            let key = rest[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let targetArg = rest[1]
            let prompt = rest[2]
            let dep = rest.count >= 4 ? rest[3].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            guard !key.isEmpty, !prompt.isEmpty else {
                return .fail(.badRequest, "chave e prompt são obrigatórios")
            }

            // Idempotência: mesma chave com mesmo conteúdo mantém o recibo.
            if let existing = items[key] {
                if existing.prompt == prompt && existing.dependsOn == dep {
                    return PeepResponse(ok: true, message: "tarefa '\(key)' já registrada (UUID \(existing.uuid), estado: \(existing.status.rawValue))")
                }
                return .fail(.badRequest, "chave '\(key)' já existe com outro conteúdo (estado: \(existing.status.rawValue)). Use uma chave nova para correções.")
            }

            guard let targetTab = state.resolve(targetArg, from: fromTab?.shortID) else {
                return .fail(.notFound, "agente ausente ou nome ambíguo, confira o id em peep list: '\(targetArg)'")
            }
            if targetTab.id == fromTab?.id {
                return .fail(.badRequest, "um terminal não pode enviar tarefa para si mesmo")
            }

            let uuid = String(UUID().uuidString.prefix(8)).lowercased()
            let blocked: Bool
            if let dep, !dep.isEmpty {
                blocked = items[dep]?.status != .accepted
            } else {
                blocked = false
            }

            var item = Item(
                key: key,
                uuid: uuid,
                target: targetTab.shortID,
                targetTitle: targetTab.displayTitle,
                creator: fromTab?.shortID,
                prompt: prompt,
                dependsOn: (dep?.isEmpty == false) ? dep : nil,
                status: blocked ? .waitingDependency : .dispatched,
                report: nil,
                deliveryNote: nil,
                updatedAt: Date()
            )
            items[key] = item

            if blocked, let dep {
                return PeepResponse(ok: true, message: "tarefa '\(key)' (UUID \(uuid)) na fila aguardando aceitação de '\(dep)'")
            }

            let res = await dispatch(item: &item, to: targetTab, from: fromTab, state: state)
            items[key] = item
            return res

        case "status":
            if let query = rest.first {
                guard let it = find(query) else { return .fail(.notFound, "tarefa '\(query)' não encontrada") }
                var lines = [
                    "chave: \(it.key)  (UUID \(it.uuid))",
                    "alvo: \(it.target) (\(it.targetTitle))",
                    "estado: \(it.status.rawValue)"
                ]
                if let dep = it.dependsOn { lines.append("depende de: \(dep)") }
                if let note = it.deliveryNote { lines.append("entrega: \(note)") }
                if let rep = it.report { lines.append("relato:\n\(rep)") }
                return PeepResponse(ok: true, output: lines.joined(separator: "\n"))
            }
            if items.isEmpty {
                return PeepResponse(ok: true, output: "Nenhuma tarefa registrada nesta sessão.")
            }
            let sorted = items.values.sorted { $0.updatedAt < $1.updatedAt }
            let out = sorted.map { it in
                let dep = it.dependsOn.map { " [após \($0)]" } ?? ""
                let rep = it.report.map { " — " + String($0.prefix(80)).replacingOccurrences(of: "\n", with: " ") } ?? ""
                return "• \(it.key) (\(it.uuid)) → \(it.target) \(it.targetTitle): \(it.status.rawValue)\(dep)\(rep)"
            }.joined(separator: "\n")
            return PeepResponse(ok: true, output: out)

        case "report":
            guard rest.count >= 2 else {
                return .fail(.badRequest, "uso: peep task report <UUID|chave> \"<resultado>\"")
            }
            let q = rest[0]
            let body = rest.dropFirst().joined(separator: " ")
            guard var it = find(q) else { return .fail(.notFound, "tarefa '\(q)' não encontrada") }
            it.report = body
            it.status = .reported
            it.updatedAt = Date()
            items[it.key] = it
            AgentEventBus.shared.emit(.responseCompleted, terminal: fromTab?.shortID ?? it.target,
                                      peer: it.creator, detail: "task \(it.key) reportada")
            return PeepResponse(ok: true, message: "relato registrado para '\(it.key)' (UUID \(it.uuid)). Aguardando `peep task accept \(it.key)`.")

        case "accept":
            guard let q = rest.first else {
                return .fail(.badRequest, "uso: peep task accept <chave|UUID>")
            }
            guard var it = find(q) else { return .fail(.notFound, "tarefa '\(q)' não encontrada") }
            it.status = .accepted
            it.updatedAt = Date()
            items[it.key] = it

            // Libera tarefas dependentes desta chave
            var unlocked: [String] = []
            let waiting = items.values.filter { $0.dependsOn == it.key && $0.status == .waitingDependency }
            for var depItem in waiting {
                if let tab = state.resolve(depItem.target, from: fromTab?.shortID) {
                    let r = await dispatch(item: &depItem, to: tab, from: fromTab, state: state)
                    items[depItem.key] = depItem
                    unlocked.append("\(depItem.key) (\(r.ok ? "enviada" : "falhou"))")
                } else {
                    depItem.status = .failed
                    depItem.deliveryNote = "terminal \(depItem.target) não está mais disponível"
                    items[depItem.key] = depItem
                    unlocked.append("\(depItem.key) (alvo ausente)")
                }
            }
            let suffix = unlocked.isEmpty ? "" : "\nliberadas: " + unlocked.joined(separator: ", ")
            return PeepResponse(ok: true, message: "tarefa '\(it.key)' aceita.\(suffix)")

        default:
            return .fail(.badRequest, "subcomando desconhecido: '\(sub)'. Use send, status, report ou accept.")
        }
    }

    private func dispatch(item: inout Item, to targetTab: TabModel, from fromTab: TabModel?, state: AppState) async -> PeepResponse {
        let decorated = Orchestrator.decorate(
            """
            [Tarefa '\(item.key)' · UUID \(item.uuid)]
            \(item.prompt)

            Quando concluir, reporte com:
            peep task report \(item.uuid) "<resultado, evidência e limites>"
            """,
            from: fromTab
        )
        let r = await Readiness.deliver(decorated, to: state.session(for: targetTab))
        item.status = r.ok ? .dispatched : .failed
        item.deliveryNote = r.message
        item.updatedAt = Date()
        if r.ok, let f = fromTab {
            AgentEventBus.shared.emit(.delegated, terminal: f.shortID, peer: targetTab.shortID, detail: "task \(item.key)")
        }
        let msg = "tarefa '\(item.key)' (UUID \(item.uuid)) → \(targetTab.shortID) (\(targetTab.displayTitle)): \(r.message)"
        return r.ok ? PeepResponse(ok: true, code: r.code, message: msg) : .fail(r.code ?? .failed, msg)
    }
}
