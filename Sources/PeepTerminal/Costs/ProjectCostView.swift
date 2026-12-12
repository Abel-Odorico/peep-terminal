import SwiftUI

/// Botão "$" (na barra ou no cabeçalho do painel) que abre o relatório de custos e rateio do projeto.
struct ProjectCostButton: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var store = ProjectCostStore.shared
    let cwd: String
    var compact: Bool = false
    @PState private var open = false

    private var root: String { ProjectCostStore.projectRoot(for: cwd) }
    private var enabled: Bool { settings.isCostMonitoringEnabled(forRoot: root) }

    var body: some View {
        Button {
            open.toggle()
            if open && enabled {
                store.refresh(settings: settings, forceRescan: store.lastUpdated == nil)
            }
        } label: {
            Image(systemName: "dollarsign.circle")
                .foregroundColor(open ? .adlGold : (enabled ? .adlText : .adlDim))
                .frame(width: compact ? 16 : 20, height: compact ? 16 : 20)
        }
        .buttonStyle(.plain)
        .help("Custos e tempo deste projeto")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ProjectCostPopover(cwd: cwd, root: root)
                .environmentObject(settings)
                .background(Color.adlBG)
        }
    }
}

private struct ProjectCostPopover: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var store = ProjectCostStore.shared
    let cwd: String
    let root: String
    @PState private var showPlanEditor = false

    private var enabled: Bool { settings.isCostMonitoringEnabled(forRoot: root) }
    private var report: ProjectCostReport? { store.reportsByRoot[root] }
    private var projectName: String { URL(fileURLWithPath: root).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(projectName).font(ADLFont.heading(13)).foregroundColor(.adlText).lineLimit(1)
                    Text(root).font(ADLFont.body(10)).foregroundColor(.adlDim).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if store.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if enabled {
                    Button { store.refresh(settings: settings, forceRescan: true) } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain).foregroundColor(.adlDim).help("Atualizar histórico local")
                }
            }

            if !enabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Monitoramento de custos desligado para este projeto.")
                        .font(ADLFont.body(11.5)).foregroundColor(.adlDim)
                    HStack(spacing: 8) {
                        Button("Ativar neste projeto") {
                            settings.setCostMonitoring(true, forRoot: root)
                            store.refresh(settings: settings, forceRescan: true)
                        }
                        .buttonStyle(ADLButtonStyle())
                        Button("Ativar para todos") {
                            settings.monitorAllProjectCosts = true
                            store.refresh(settings: settings, forceRescan: true)
                        }
                        .buttonStyle(.plain).font(ADLFont.label(11)).foregroundColor(.adlGold)
                    }
                }
                .padding(.vertical, 6)
            } else if let r = report, r.hasRecords {
                // KPIs principais
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    kpiCard("Tempo ativo", ProjectCostStore.formatDuration(r.activeSeconds),
                            sub: "Agente: \(ProjectCostStore.formatDuration(r.agentSeconds))")
                    kpiCard("Equivalente API", ProjectCostStore.formatUSD(r.apiEquivalentUSD),
                            sub: "\(ProjectCostStore.formatTokens(r.totalTokens)) tokens")
                    kpiCard("Assinaturas acumuladas", ProjectCostStore.formatUSD(r.planShareToDateUSD),
                            sub: hasAnyPlan ? "Rateio por mês neste Mac" : "Informe a mensalidade abaixo",
                            highlight: r.planShareToDateUSD > 0)
                    kpiCard("Meses medidos", "\(r.byMonth.count)",
                            sub: r.byMonth.first?.month ?? "—")
                }

                if r.partialHistory {
                    warningLine("Parte do histórico local está indisponível. Os valores podem estar incompletos.")
                }
                if !r.undatedProviders.isEmpty {
                    let names = r.undatedProviders.map(\.label).joined(separator: ", ")
                    warningLine("Registros sem data (\(names)) ficam fora do rateio.")
                }

                // Por provedor / modelo
                if !r.byModel.isEmpty {
                    PopHeader(title: "Por modelo")
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(r.byModel.prefix(8)) { row in
                                HStack(spacing: 6) {
                                    Text(row.provider.label).font(ADLFont.label(9.5))
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(Color.adlPanel2).clipShape(Capsule())
                                    Text(row.model).font(ADLFont.body(11)).foregroundColor(.adlText).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(ProjectCostStore.formatTokens(row.bucket.totalTokens))
                                        .font(ADLFont.label(10)).foregroundColor(.adlDim)
                                    Text(ProjectCostStore.formatUSD(row.bucket.apiUSD))
                                        .font(ADLFont.heading(11)).foregroundColor(.adlText)
                                }
                                .padding(.horizontal, 6).padding(.vertical, 3)
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }

                // Histórico mensal
                if !r.byMonth.isEmpty {
                    PopHeader(title: "Histórico mensal", trailing: "API · Plano")
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(r.byMonth.prefix(6)) { m in
                                HStack {
                                    Text(m.month).font(.system(size: 11, design: .monospaced)).foregroundColor(.adlText)
                                    Spacer()
                                    Text(ProjectCostStore.formatTokens(m.tokens)).font(ADLFont.label(10)).foregroundColor(.adlDim)
                                    Text(ProjectCostStore.formatUSD(m.apiUSD)).font(ADLFont.body(11)).foregroundColor(.adlText).frame(width: 58, alignment: .trailing)
                                    Text(ProjectCostStore.formatUSD(m.planShareUSD)).font(ADLFont.heading(11)).foregroundColor(.adlGold).frame(width: 58, alignment: .trailing)
                                }
                                .padding(.horizontal, 6).padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(maxHeight: 90)
                }

                Text("O tempo é atualizado ao encerrar cada turno. Períodos simultâneos contam uma vez no projeto e separadamente por agente.")
                    .font(ADLFont.body(10)).foregroundColor(.adlDim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Monitoramento ativo. Aguardando a CLI registrar o consumo deste projeto.")
                        .font(ADLFont.body(11.5)).foregroundColor(.adlDim)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Abas da mesma raiz Git compartilham o histórico de Claude Code (~/.claude) e Codex (~/.codex).")
                        .font(ADLFont.body(10)).foregroundColor(.adlDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
            }

            Divider().background(Color.adlStroke)

            // Editor rápido de mensalidades (rateio)
            DisclosureGroup("Mensalidade dos planos (USD/mês)", isExpanded: $showPlanEditor) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Informe a mensalidade atual para estimar a parte de cada projeto por mês, proporcional aos tokens registrados neste Mac. Deixe 0 se não tiver plano.")
                        .font(ADLFont.body(10)).foregroundColor(.adlDim)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        feeField("Claude", value: $settings.claudePlanFee)
                        feeField("Codex", value: $settings.codexPlanFee)
                        feeField("Gemini", value: $settings.geminiPlanFee)
                    }
                }
                .padding(.top, 4)
            }
            .font(ADLFont.label(10.5)).foregroundColor(.adlText)
            .onChange(of: settings.claudePlanFee) { _, _ in store.recomputeShares(settings: settings) }
            .onChange(of: settings.codexPlanFee) { _, _ in store.recomputeShares(settings: settings) }
            .onChange(of: settings.geminiPlanFee) { _, _ in store.recomputeShares(settings: settings) }
        }
        .padding(14)
        .frame(width: 390)
        .onAppear {
            if enabled && store.lastUpdated == nil {
                store.refresh(settings: settings, forceRescan: true)
            }
        }
    }

    private var hasAnyPlan: Bool {
        settings.claudePlanFee > 0 || settings.codexPlanFee > 0 || settings.geminiPlanFee > 0
    }

    private func kpiCard(_ title: String, _ value: String, sub: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(ADLFont.label(9)).foregroundColor(.adlDim)
            Text(value).font(ADLFont.title(16)).foregroundColor(highlight ? .adlGold : .adlText)
            Text(sub).font(ADLFont.body(9.5)).foregroundColor(.adlDim).lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.adlPanel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke, lineWidth: 1))
    }

    private func warningLine(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundColor(.adlGold)
            Text(text).font(ADLFont.body(10)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(6)
        .background(Color.adlGold.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func feeField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(ADLFont.label(9.5)).foregroundColor(.adlDim)
            TextField("0", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }
    }
}
