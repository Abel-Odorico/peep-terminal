import SwiftUI

/// Preview editável do plano do ▶. Nada é criado até "Montar e iniciar".
struct PlanPreview: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let draft: PlanDraft
    @PState private var plan: TeamPlan
    @PState private var answers: [String]
    @PState private var autoModel: Bool
    @PState private var started = false

    private static let clis: [LaunchCLI] = [.claude, .codex, .gemini]

    init(draft: PlanDraft, autoModel: Bool) {
        self.draft = draft
        _plan = PState(wrappedValue: draft.plan)
        _answers = PState(wrappedValue: Array(repeating: "", count: draft.plan.questions.count))
        _autoModel = PState(wrappedValue: autoModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "▶", title: draft.reorchestrate ? "Re-orquestrar o time" : "Planejar o time")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !plan.rationale.isEmpty {
                        Text(plan.rationale).font(ADLFont.body(12)).foregroundColor(.adlDim)
                    }
                    agentsSection
                    if !plan.resources.isEmpty { resourcesSection }
                    if !plan.questions.isEmpty { questionsSection }
                    Toggle("Deixar o Peep escolher o modelo (pelo nível, ver Ajustes → Orquestração)", isOn: $autoModel)
                        .font(ADLFont.body(12))
                        .onChange(of: autoModel) { _, on in settings.autoModel = on }
                }.padding(16)
            }
            Divider()
            HStack {
                Text("\(plan.agents.count) agente(s) · \(plan.resources.count) navegador(es)")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim)
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(ADLButtonStyle(prominent: false))
                Button("Montar e iniciar") { start() }.buttonStyle(ADLButtonStyle()).disabled(!canStart)
            }.padding(16)
        }
    }

    private var canStart: Bool {
        let names = plan.agents.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }
        guard !names.contains(""), Set(names).count == names.count else { return false }
        if draft.reorchestrate { return !plan.agents.isEmpty || !plan.resources.isEmpty }
        return plan.agents.filter(\.leader).count == 1
    }

    // MARK: Agentes
    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(number: "01", title: draft.reorchestrate ? "Agentes novos" : "Agentes")
                Spacer()
                Button("Adicionar agente") {
                    var a = TeamPlan.Agent(); a.name = "Agente \(plan.agents.count + 1)"
                    a.leader = !draft.reorchestrate && plan.agents.isEmpty
                    plan.agents.append(a)
                }.buttonStyle(.plain).font(ADLFont.label(11)).foregroundColor(.adlGold)
                    .disabled(plan.agents.count >= Planner.maxAgents)
            }
            if plan.agents.isEmpty {
                Text("Nenhum agente novo.").font(ADLFont.body(12)).foregroundColor(.adlDim)
            }
            ForEach($plan.agents) { $a in agentCard($a) }
        }
    }

    private func agentCard(_ a: Binding<TeamPlan.Agent>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if a.wrappedValue.leader { Text("🎼") }
                TextField("Nome", text: a.name).textFieldStyle(.roundedBorder).frame(width: 160)
                TextField("Papel", text: a.role).textFieldStyle(.roundedBorder)
                Button { plan.agents.removeAll { $0.id == a.wrappedValue.id } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundColor(.adlDim).help("Remover agente")
            }
            HStack(spacing: 12) {
                Picker("CLI", selection: a.cli) {
                    ForEach(Self.clis) { Text($0.label).tag($0.rawValue) }
                }.frame(width: 150)
                Picker("Nível", selection: a.tier) {
                    Text("Leve").tag("leve"); Text("Médio").tag("medio"); Text("Pesado").tag("pesado")
                }.frame(width: 160)
                if !draft.reorchestrate {
                    Toggle("Líder", isOn: Binding(get: { a.wrappedValue.leader }, set: { on in
                        guard on else { return }  // sempre exatamente um líder: escolher outro desmarca este
                        for i in plan.agents.indices { plan.agents[i].leader = plan.agents[i].id == a.wrappedValue.id }
                    }))
                }
                Spacer()
                if autoModel {
                    let m = settings.tierModel(cli: a.wrappedValue.launchCLI, tier: a.wrappedValue.tier)
                    Text(m.isEmpty ? "modelo padrão" : m).font(ADLFont.body(11)).foregroundColor(.adlDim)
                }
            }
            TextField("Tarefa", text: a.task, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3)
            Picker("Aprovações", selection: a.launchMode) {
                ForEach(LaunchMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).font(ADLFont.body(12))
            if a.wrappedValue.launchMode == .acceptEdits {
                Text("Grava e edita arquivos do projeto sem perguntar (ex.: relatórios). Comandos de shell continuam pedindo aprovação.")
                    .font(ADLFont.label(11)).foregroundColor(.adlDim)
            }
            if a.wrappedValue.launchMode == .skipPermissions {
                Text("⚠️ Este agente vai rodar comandos e editar arquivos sem pedir sua aprovação. Use só em pasta de confiança, com backup ou git.")
                    .font(ADLFont.label(11)).foregroundColor(.red)
            }
        }
        .padding(10)
        .background(Color.adlPanel)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(a.wrappedValue.leader ? Color.adlTerracotta : Color.adlStroke))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Recursos
    private var resourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(number: "02", title: "Recursos")
            ForEach($plan.resources) { $r in
                HStack {
                    Image(systemName: "globe").foregroundColor(.adlGold)
                    TextField("URL", text: $r.url).textFieldStyle(.roundedBorder)
                    Text(r.connectTo.isEmpty ? "sem cabo" : "→ " + r.connectTo.joined(separator: ", "))
                        .font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                    Button { plan.resources.removeAll { $0.id == r.id } } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundColor(.adlDim)
                }
            }
        }
    }

    // MARK: Perguntas
    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(number: "03", title: "Perguntas do planner")
            Text("As respostas vão no briefing do líder.").font(ADLFont.body(11)).foregroundColor(.adlDim)
            ForEach(plan.questions.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.questions[i]).font(ADLFont.body(12))
                    TextField("Sua resposta (opcional)", text: Binding(
                        get: { i < answers.count ? answers[i] : "" },
                        set: { if i < answers.count { answers[i] = $0 } }))
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    private func start() {
        guard !started else { return }   // segundo clique durante o fechamento montaria o time duas vezes
        started = true
        var d = draft
        d.plan = plan
        Planner.validate(&d.plan, leaderCLI: plan.agents.first(where: \.leader)?.launchCLI ?? .claude,
                         existing: d.reorchestrate ? runningTeam : [], reorchestrate: d.reorchestrate)
        let auto = autoModel
        dismiss()
        TeamBuilder.build(d, answers: answers, autoModel: auto, state: state)
    }

    private var runningTeam: [TabModel] {
        state.workspaces.first { $0.id == draft.workspaceID }?.tabs.filter {
            $0.teamNoteID == draft.noteID && ($0.kind == .web || state.sessions[$0.id]?.running == true)
        } ?? []
    }
}
