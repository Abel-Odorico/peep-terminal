import SwiftUI

/// Estado do bloco de produtividade: qual sheet está aberto, rascunhos do editor de prompt
/// e o pedido de "Explicar saída". Só um sheet por vez (o SwiftUI ignora um segundo sheet aberto).
@MainActor
final class ProductivityCenter: ObservableObject {
    static let shared = ProductivityCenter()

    enum Sheet: String, Identifiable {
        case promptEditor, shortcuts, explain
        var id: String { rawValue }
    }

    @Published var sheet: Sheet?
    var showPromptEditor: Bool { sheet == .promptEditor }
    var showShortcuts: Bool { sheet == .shortcuts }
    var showExplain: Bool { sheet == .explain }

    // MARK: Editor de prompt
    /// Rascunho por aba de terminal. Só em memória: some quando o app fecha.
    @Published var drafts: [UUID: String] = [:]
    /// Terminal que recebe o texto, fixado quando o editor abre.
    @Published private(set) var editorTabID: UUID?

    func openPromptEditor(_ state: AppState) {
        guard sheet == nil else { return }
        editorTabID = state.currentWorkspace.selectedTab
        sheet = .promptEditor
    }

    func openShortcuts() {
        guard sheet == nil else { return }
        sheet = .shortcuts
    }

    /// Terminal vivo que recebe o rascunho (nil para aba web, terminal encerrado ou nenhuma aba).
    func editorTarget(_ state: AppState) -> TerminalSession? {
        guard let id = editorTabID, let s = state.sessions[id], s.running else { return nil }
        return s
    }

    /// Cola o rascunho como bracketed paste, sem Enter. O usuário confere e confirma no terminal.
    func insertDraft(_ state: AppState) {
        guard let id = editorTabID, let session = editorTarget(state) else { return }
        let text = TerminalSession.sanitize(drafts[id] ?? "")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        session.sendRaw("\u{1B}[200~" + text + "\u{1B}[201~")
        drafts[id] = nil
        sheet = nil
        state.flash("Prompt inserido (sem Enter)")
        // O foco volta ao terminal depois que o sheet fecha.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            session.focus()
        }
    }

    // MARK: Explicar saída
    @Published private(set) var explainBusy = false
    @Published private(set) var explainResult: String?
    @Published private(set) var explainError: String?
    @Published private(set) var explainTitle = ""
    @Published private(set) var explainMasked = 0
    private var explainTask: Task<Void, Never>?

    static let explainSystemPrompt = """
    Você é um assistente de terminal. Recebe as últimas linhas de um terminal macOS e responde em português do Brasil, \
    de forma curta e direta, em três partes: 1) O que aconteceu. 2) O erro, se houver, e a causa provável. \
    3) O próximo passo, com o comando exato quando fizer sentido. \
    Use só o que está no texto. Se faltar informação, diga o que falta em vez de inventar. \
    Trechos [MASCARADO] são segredos ocultados de propósito: não tente adivinhá-los.
    """

    func explain(_ state: AppState) {
        guard sheet == nil || sheet == .explain else { return }
        explainTask?.cancel()
        explainResult = nil
        explainError = nil
        explainMasked = 0
        sheet = .explain

        guard let id = state.currentWorkspace.selectedTab, let session = state.sessions[id] else {
            explainTitle = ""
            explainError = "Nenhum terminal ativo. Selecione uma aba de terminal e tente de novo."
            return
        }
        let tab = state.tab(id)
        explainTitle = tab?.displayTitle ?? session.shortID
        let raw = session.recentText(lines: 120)
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            explainError = "O terminal ainda não mostrou nada para explicar."
            return
        }
        let (masked, count) = SecretMasker.mask(raw)
        explainMasked = count
        let cliName = tab?.cli.label ?? "Terminal"
        let messages = [
            ChatMessage(role: .system, content: Self.explainSystemPrompt),
            ChatMessage(role: .user, content: "Terminal: \(explainTitle) (\(cliName))\n\nÚltimas linhas:\n```\n\(masked)\n```")
        ]
        let client = AIClient(settings: state.settings)
        explainBusy = true
        explainTask = Task { @MainActor [weak self] in
            do {
                let answer = try await client.chat(messages)
                guard !Task.isCancelled else { return }
                self?.explainResult = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                guard !Task.isCancelled else { return }
                self?.explainError = Self.friendly(error)
            }
            self?.explainBusy = false
        }
    }

    func cancelExplain() {
        explainTask?.cancel(); explainTask = nil
        explainBusy = false
    }

    private static func friendly(_ error: Error) -> String {
        if let ai = error as? AIError, case .missingKey = ai {
            return "Falta a chave de IA. Abra Ajustes (⌘,) → IA e voz, cole a chave e toque em \"Salvar chave no Keychain\"."
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost: return "Sem conexão com a internet."
            case .timedOut: return "O provedor de IA demorou demais para responder. Tente de novo."
            case .cannotFindHost, .cannotConnectToHost: return "Não foi possível falar com o provedor. Confira a URL base em Ajustes → IA e voz."
            default: break
            }
        }
        return error.localizedDescription
    }
}

/// Anexa os sheets de produtividade e reaplica os ajustes do terminal quando mudam.
/// Recebe o estado por parâmetro: o modificador fica fora do `.environmentObject` do RootView.
struct ProductivitySheets: ViewModifier {
    @ObservedObject var center = ProductivityCenter.shared
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings

    func body(content: Content) -> some View {
        content
            .sheet(item: $center.sheet) { kind in
                Group {
                    switch kind {
                    case .promptEditor: PromptEditorView()
                    case .shortcuts: ShortcutsView()
                    case .explain: ExplainOutputView()
                    }
                }
                .environmentObject(state).environmentObject(settings).environmentObject(center)
                .preferredColorScheme(settings.colorScheme)
            }
            .onChange(of: settings.scrollbackLines) { _, _ in state.applyAppearanceToAll() }
            .onChange(of: settings.scrollSensitivity) { _, _ in state.applyAppearanceToAll() }
    }
}

/// Cabeçalho dos sheets de produtividade: rótulo numerado e Fechar, sobre o fundo do tema.
struct ProductivityHeader: View {
    @Environment(\.dismiss) private var dismiss
    let number: String
    let title: String
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionLabel(number: number, title: title)
                Spacer()
                Button("Fechar") { dismiss() }
                    .buttonStyle(ADLButtonStyle(prominent: false))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Rectangle().fill(Color.adlStroke).frame(height: 1)
        }
        .background(Color.adlBG)
    }
}
