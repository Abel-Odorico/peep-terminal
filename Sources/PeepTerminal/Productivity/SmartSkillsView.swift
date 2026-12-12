import SwiftUI

struct SmartSkillSuggestion: Identifiable, Hashable {
    let resource: AIResource
    let reason: String
    var id: String { resource.id }
}

/// Motor do Smart Skills: coleta recorte leve da tela + arquivos de contexto do projeto,
/// mascara segredos com SecretMasker e pede à IA (BYOK) recomendações dentre as skills instaladas.
enum SmartSkillsEngine {
    private static let contextFiles = ["CLAUDE.md", "AGENTS.md", "README.md", "Package.swift", "package.json", "pyproject.toml"]

    static func suggest(screenText: String, cwd: String, settings: AppSettings) async throws -> (suggestions: [SmartSkillSuggestion], maskedCount: Int) {
        let installed = await Task.detached(priority: .userInitiated) {
            AIResourceScanner.scan()
        }.value
        guard !installed.isEmpty else { return ([], 0) }

        let root = ProjectCostStore.projectRoot(for: cwd)
        var rawContext = "Pasta: \(URL(fileURLWithPath: root).lastPathComponent)\n"
        if !screenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawContext += "\nTELA RECENTE DO TERMINAL:\n" + String(screenText.suffix(2500)) + "\n"
        }

        let fm = FileManager.default
        for name in contextFiles {
            let p = (root as NSString).appendingPathComponent(name)
            guard fm.fileExists(atPath: p),
                  let data = fm.contents(atPath: p),
                  let txt = String(data: data.prefix(1600), encoding: .utf8) else { continue }
            rawContext += "\nARQUIVO \(name):\n\(txt)\n"
        }

        let (maskedContext, maskedCount) = SecretMasker.mask(rawContext)

        let catalog = installed.prefix(120).map { r in
            let sum = r.summary.isEmpty ? "" : " — \(r.summary.prefix(120))"
            return "- id: \(r.id) | tipo: \(r.kind.label) | origem: \(r.source.rawValue) | nome: \(r.name)\(sum)"
        }.joined(separator: "\n")

        let system = """
        Você recomenda skills, agents, comandos e MCPs instalados no Mac do usuário para a tarefa atual no terminal.
        Devolva APENAS um array JSON válido (sem markdown, sem texto fora do JSON) com no máximo 6 itens mais relevantes, neste formato:
        [{"id":"<id exato do catálogo>","reason":"<motivo curto em 1 frase em português>"}]
        Se nenhum combinar bem, devolva [].
        """
        let user = """
        CONTEXTO DO PROJETO E TERMINAL:
        \(maskedContext)

        CATÁLOGO INSTALADO:
        \(catalog)
        """

        let raw = try await AIClient(settings: settings).chat([
            ChatMessage(role: .system, content: system),
            ChatMessage(role: .user, content: user)
        ])

        let byID = Dictionary(installed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byName = Dictionary(installed.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let parsed = decodeSuggestions(raw, byID: byID, byName: byName)
        return (parsed, maskedCount)
    }

    private static func decodeSuggestions(_ raw: String, byID: [String: AIResource], byName: [String: AIResource]) -> [SmartSkillSuggestion] {
        struct Wire: Decodable { let id: String; let reason: String }
        let clean = raw.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let a = clean.firstIndex(of: "["), let b = clean.lastIndex(of: "]"), a <= b,
              let list = try? JSONDecoder().decode([Wire].self, from: Data(clean[a...b].utf8)) else {
            return []
        }
        var seen = Set<String>()
        var out: [SmartSkillSuggestion] = []
        for w in list {
            let res = byID[w.id] ?? byName[w.id.lowercased()]
            guard let res, seen.insert(res.id).inserted else { continue }
            out.append(SmartSkillSuggestion(resource: res, reason: w.reason.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return out
    }
}

/// Botão 🪄 na toolbar: analisa o contexto do terminal ativo e sugere skills/comandos/MCPs.
struct SmartSkillsTool: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @PState private var loading = false
    @PState private var errorText: String? = nil
    @PState private var suggestions: [SmartSkillSuggestion] = []
    @PState private var selected: Set<String> = []
    @PState private var maskedCount = 0
    @PState private var analyzed = false

    private var activeTab: TabModel? {
        guard let id = state.currentWorkspace.selectedTab, let t = state.tab(id), t.kind == .terminal else { return nil }
        return t
    }

    var body: some View {
        ToolbarPopover(icon: "wand.and.stars", help: "Smart Skills: sugere skills instaladas para a tarefa atual", width: 380) { close in
            PopHeader(title: "Smart Skills", trailing: activeTab?.displayTitle)

            if activeTab == nil {
                PopNote(text: "Selecione um terminal para analisar o contexto do projeto.")
            } else {
                HStack(spacing: 8) {
                    Button {
                        runAnalysis()
                    } label: {
                        Label(loading ? "Analisando…" : (analyzed ? "Reanalisar" : "Analisar contexto"),
                              systemImage: "sparkles")
                    }
                    .buttonStyle(ADLButtonStyle())
                    .disabled(loading)

                    if loading { ProgressView().controlSize(.small) }
                    Spacer()
                    if maskedCount > 0 {
                        Text("\(maskedCount) segredo(s) mascarado(s)")
                            .font(ADLFont.label(9.5)).foregroundColor(.adlGold)
                    }
                }
                .padding(.vertical, 4)

                if let err = errorText {
                    Text(err).font(ADLFont.body(11)).foregroundColor(.adlTerracotta)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if analyzed && !loading && errorText == nil && suggestions.isEmpty {
                    PopNote(text: "Nenhuma skill instalada combinou diretamente com o contexto atual.")
                }

                if !suggestions.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(suggestions) { item in
                                let on = selected.contains(item.id)
                                Button {
                                    if on { selected.remove(item.id) } else { selected.insert(item.id) }
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: on ? "checkmark.square.fill" : "square")
                                            .foregroundColor(on ? .adlGold : .adlDim)
                                            .padding(.top, 2)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(item.resource.name).font(ADLFont.heading(12)).foregroundColor(.adlText)
                                                Text(item.resource.source.rawValue).font(ADLFont.label(9))
                                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                                    .background(Color.adlPanel2).clipShape(Capsule())
                                                    .foregroundColor(.adlDim)
                                                Text(item.resource.kind.label).font(ADLFont.label(9)).foregroundColor(.adlDim)
                                            }
                                            Text(item.reason).font(ADLFont.body(10.5)).foregroundColor(.adlDim)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(7)
                                    .background(on ? Color.adlGold.opacity(0.1) : Color.adlPanel)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(on ? Color.adlGold.opacity(0.5) : Color.adlStroke, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 240)

                    HStack {
                        Button("Adicionar ao prompt") {
                            insertSelected(close: close)
                        }
                        .buttonStyle(ADLButtonStyle())
                        .disabled(selected.isEmpty)
                        Spacer()
                        Text("Cola sem enviar Enter").font(ADLFont.body(10)).foregroundColor(.adlDim)
                    }
                    .padding(.top, 4)
                }

                PopNote(text: "Só roda ao clicar. Envia recorte da tela visível e manifests (README, CLAUDE.md, AGENTS.md) com segredos ofuscados.")
            }
        }
    }

    private func runAnalysis() {
        guard let tab = activeTab else { return }
        let screen = state.sessions[tab.id]?.recentText(lines: 45) ?? ""
        let cwd = tab.cwd
        loading = true
        errorText = nil
        Task { @MainActor in
            defer { loading = false; analyzed = true }
            do {
                let res = try await SmartSkillsEngine.suggest(screenText: screen, cwd: cwd, settings: settings)
                suggestions = res.suggestions
                maskedCount = res.maskedCount
                selected = Set(res.suggestions.prefix(2).map(\.id))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func insertSelected(close: () -> Void) {
        guard let tab = activeTab else { return }
        let chosen = suggestions.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let text = chosen.map { $0.resource.invocation.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") + " "
        let s = state.session(for: tab)
        s.sendRaw(text)
        s.focus()
        close()
        state.flash("\(chosen.count) skill(s) adicionada(s) ao prompt")
    }
}
