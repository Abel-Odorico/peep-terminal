import Foundation

/// Plano de time devolvido pela IA. Campos extras (`id`, `skipApprovals`) são só da UI e não vão no JSON.
struct TeamPlan: Codable {
    struct Agent: Codable, Identifiable {
        var id = UUID()
        var name: String = ""
        var role: String = ""
        var cli: String = "claude"
        var tier: String = "medio"
        var leader: Bool = false
        var task: String = ""
        var skipApprovals = false   // legado; o modo de verdade é `launchMode`
        var launchMode: LaunchMode = .normal

        enum CodingKeys: String, CodingKey { case name, role, cli, tier, leader, task }
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
            cli = (try? c.decodeIfPresent(String.self, forKey: .cli)) ?? "claude"
            tier = (try? c.decodeIfPresent(String.self, forKey: .tier)) ?? "medio"
            leader = (try? c.decodeIfPresent(Bool.self, forKey: .leader)) ?? false
            task = (try? c.decodeIfPresent(String.self, forKey: .task)) ?? ""
        }
        var launchCLI: LaunchCLI { LaunchCLI(rawValue: cli) ?? .claude }
    }
    struct Resource: Codable, Identifiable {
        var id = UUID()
        var kind: String = "browser"
        var url: String = ""
        var connectTo: [String] = []

        enum CodingKeys: String, CodingKey { case kind, url, connectTo }
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "browser"
            url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
            connectTo = (try? c.decodeIfPresent([String].self, forKey: .connectTo)) ?? []
        }
    }
    var agents: [Agent] = []
    var resources: [Resource] = []
    var questions: [String] = []
    var rationale: String = ""

    enum CodingKeys: String, CodingKey { case agents, resources, questions, rationale }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        agents = (try? c.decodeIfPresent([Agent].self, forKey: .agents)) ?? []
        resources = (try? c.decodeIfPresent([Resource].self, forKey: .resources)) ?? []
        questions = (try? c.decodeIfPresent([String].self, forKey: .questions)) ?? []
        rationale = (try? c.decodeIfPresent(String.self, forKey: .rationale)) ?? ""
    }
}

/// O que o sheet de preview edita. `reorchestrate` = só acrescentar ao time que já está rodando.
struct PlanDraft: Identifiable {
    let id = UUID()
    var noteID: UUID
    var workspaceID: UUID
    var plan: TeamPlan
    var reorchestrate: Bool
    var leaderTabID: UUID? = nil
}

enum PlannerError: LocalizedError {
    case noJSON(String)
    var errorDescription: String? {
        switch self { case .noJSON(let raw): return "O planner não devolveu JSON válido: \(raw.prefix(160))" }
    }
}

@MainActor
enum Planner {
    static let maxAgents = 6

    static let systemPrompt = """
    Você planeja times de agentes de código (CLIs claude, codex, gemini) no Peep Terminal. Leia o briefing e devolva \
    SÓ um objeto JSON, sem texto fora dele, neste formato:
    {"agents":[{"name":"...","role":"...","cli":"claude|codex|gemini","tier":"leve|medio|pesado","leader":true,"task":"..."}],
     "resources":[{"kind":"browser","url":"https://...","connectTo":["nome do agente"]}],
     "questions":["..."],"rationale":"..."}
    Regras de dimensionamento (siga à risca):
    - Tarefa simples, curta ou sequencial (cada passo depende do anterior): 1 agente só, que é o líder.
    - Só monte time quando houver paralelismo real: divida por arquivo, módulo ou feature independente, \
    nunca por etapa de um mesmo fluxo. Dois agentes não podem editar o mesmo arquivo.
    - No máximo \(maxAgents) agentes, exatamente 1 com "leader": true. O líder coordena e integra; ele também trabalha.
    - "tier": leve para tarefas mecânicas, medio para o comum, pesado para arquitetura ou raciocínio difícil.
    - "name" curto e único (ex.: "Backend", "Testes"); "task" diz o que o agente faz, em 1 ou 2 frases.
    - "resources": só inclua navegador se o briefing pedir uma página ou URL concreta; senão, lista vazia.
    - "questions": só dúvidas que mudam o plano (no máximo 3); senão, lista vazia.
    - "rationale": 1 ou 2 frases explicando o tamanho do time.
    Responda em português.
    """

    /// Pede o plano à IA. `current` = time que já está rodando (re-orquestrar: só o que falta).
    static func plan(note: CanvasNode, current: [TabModel], settings: AppSettings) async throws -> TeamPlan {
        var user = "CLI preferida do líder: \(note.cli.rawValue)\n\nBRIEFING:\n\(note.text)"
        if !current.isEmpty {
            let team = current.map { t -> String in
                t.kind == .web ? "- navegador \(t.url)"
                    : "- \(t.title) (\(t.cli.rawValue))\(t.emoji == "🎼" ? " [líder]" : ""): \(t.role ?? "")"
            }.joined(separator: "\n")
            user += """


            TIME ATUAL (já rodando, não repita nenhum):
            \(team)

            Devolva em "agents" e "resources" SÓ o que falta (agentes ou navegadores novos), com "leader": false. \
            Se nada faltar, devolva listas vazias e explique em "rationale". O total do time não passa de \(maxAgents).
            """
        }
        let model = settings.orchestrationModel.trimmingCharacters(in: .whitespaces)
        let raw = try await chat(system: systemPrompt, user: user, model: model.isEmpty ? settings.aiModel : model,
                                 settings: settings)
        var plan = try decode(raw)
        validate(&plan, leaderCLI: note.cli, existing: current, reorchestrate: !current.isEmpty)
        return plan
    }

    /// Mesmo provedor do AIClient, mas com o modelo do planner (sem mexer no aiModel salvo).
    private static func chat(system: String, user: String, model: String, settings: AppSettings) async throws -> String {
        guard let key = Keychain.get(account: AIClient.aiKeyAccount), !key.isEmpty else { throw AIError.missingKey("IA") }
        let base = settings.aiBaseURL.hasSuffix("/") ? String(settings.aiBaseURL.dropLast()) : settings.aiBaseURL
        guard let url = URL(string: base + "/chat/completions") else { throw AIError.badData }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]]
        ] as [String: Any])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let text = msg["content"] as? String else { throw AIError.badData }
        return text
    }

    /// Tira cercas ``` e pega do primeiro `{` ao último `}`.
    static func decode(_ raw: String) throws -> TeamPlan {
        let s = raw.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b,
              let plan = try? JSONDecoder().decode(TeamPlan.self, from: Data(s[a...b].utf8)) else {
            throw PlannerError.noJSON(raw)
        }
        return plan
    }

    /// Corrige o que a IA errar: CLI inválida, nível, nomes repetidos, líder ausente ou duplicado, tamanho.
    static func validate(_ plan: inout TeamPlan, leaderCLI: LaunchCLI, existing: [TabModel], reorchestrate: Bool) {
        if reorchestrate {
            // Quem já está no time não volta como "Backend 2": a IA às vezes repete o time atual.
            let names = Set(existing.flatMap { [$0.title.lowercased(), ($0.role ?? "").lowercased()] }.filter { !$0.isEmpty })
            plan.agents.removeAll { a in
                names.contains(a.name.trimmingCharacters(in: .whitespaces).lowercased())
                    || names.contains(a.role.trimmingCharacters(in: .whitespaces).lowercased())
            }
        }
        let room = max(0, maxAgents - existing.filter { $0.kind == .terminal }.count)
        if plan.agents.count > room { plan.agents = Array(plan.agents.prefix(room)) }
        var used = Set(existing.map { $0.title.lowercased() })
        for i in plan.agents.indices {
            var a = plan.agents[i]
            a.cli = a.cli.lowercased().trimmingCharacters(in: .whitespaces)
            if LaunchCLI(rawValue: a.cli) == nil || a.cli == "terminal" { a.cli = "claude" }
            a.tier = a.tier.lowercased().replacingOccurrences(of: "é", with: "e")
            if !AppSettings.tiers.contains(a.tier) { a.tier = "medio" }
            var name = a.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { name = "Agente \(i + 1)" }
            var unique = name, n = 2
            while used.contains(unique.lowercased()) { unique = "\(name) \(n)"; n += 1 }
            used.insert(unique.lowercased())
            a.name = unique
            plan.agents[i] = a
        }
        if !reorchestrate && plan.agents.isEmpty {
            var a = TeamPlan.Agent(); a.name = "Líder"; a.role = "Executa o briefing"; a.task = "Executar o briefing da nota."
            a.cli = leaderCLI == .terminal ? "claude" : leaderCLI.rawValue
            plan.agents = [a]
        }
        if reorchestrate {
            for i in plan.agents.indices { plan.agents[i].leader = false }
        } else if !plan.agents.isEmpty {
            let li = plan.agents.firstIndex { $0.leader } ?? 0
            for i in plan.agents.indices { plan.agents[i].leader = (i == li) }
            if plan.agents[li].cli != leaderCLI.rawValue, leaderCLI != .terminal { plan.agents[li].cli = leaderCLI.rawValue }
        }
        plan.resources = plan.resources.filter { $0.kind == "browser" && !$0.url.trimmingCharacters(in: .whitespaces).isEmpty }
        plan.questions = Array(plan.questions.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(3))
    }
}
