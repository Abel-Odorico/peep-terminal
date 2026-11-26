import SwiftUI

/// Editor de prompt longo (⌘⇧E). ⌘↩ cola no terminal como bracketed paste, sem Enter.
struct PromptEditorView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var center: ProductivityCenter
    @FocusState private var editorFocused: Bool

    private var tabID: UUID? { center.editorTabID }
    private var target: TerminalSession? { center.editorTarget(state) }

    private var draft: Binding<String> {
        Binding(get: { tabID.flatMap { center.drafts[$0] } ?? "" },
                set: { v in if let id = tabID { center.drafts[id] = v } })
    }

    private var targetLabel: String {
        guard let id = tabID, let tab = state.tab(id) else { return "Nenhuma aba selecionada" }
        if tab.kind == .web { return "\(tab.displayTitle) é uma aba web" }
        if target == nil { return "\(tab.displayTitle) (terminal encerrado)" }
        return "\(tab.displayTitle) · \(tab.cli.label)"
    }

    private var isEmpty: Bool { draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ProductivityHeader(number: "07", title: "Editor de prompt")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: target == nil ? "exclamationmark.triangle" : "arrow.down.to.line")
                        .foregroundColor(target == nil ? .adlTerracotta : .adlGold)
                    Text("Vai entrar em:").font(ADLFont.label(11)).foregroundColor(.adlDim)
                    Text(targetLabel).font(ADLFont.heading(12)).foregroundColor(.adlText)
                    Spacer()
                    Text("\(draft.wrappedValue.count) caracteres").font(ADLFont.body(11)).foregroundColor(.adlDim)
                }
                TextEditor(text: draft)
                    .focused($editorFocused)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.adlPanel)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
                HStack {
                    Text("O texto é colado como bloco e não envia Enter: confira no terminal antes de confirmar. O rascunho fica guardado por terminal enquanto o app estiver aberto.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button("Limpar") { if let id = tabID { center.drafts[id] = nil } }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                        .disabled(isEmpty)
                    Button("Inserir no terminal  ⌘↩") { center.insertDraft(state) }
                        .buttonStyle(ADLButtonStyle())
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(target == nil || isEmpty)
                        .opacity(target == nil || isEmpty ? 0.5 : 1)
                }
            }
            .padding(16)
        }
        .background(Color.adlBG)
        .peepSheet(680, 480)
        .onAppear { editorFocused = true }
    }
}
