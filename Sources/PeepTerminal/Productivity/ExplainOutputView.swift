import SwiftUI
import AppKit

/// Resposta do "Explicar saída do terminal" (⌘⇧X).
struct ExplainOutputView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var center: ProductivityCenter

    var body: some View {
        VStack(spacing: 0) {
            ProductivityHeader(number: "09", title: "Explicar saída")
            VStack(alignment: .leading, spacing: 12) {
                if !center.explainTitle.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal").foregroundColor(.adlGold)
                        Text(center.explainTitle).font(ADLFont.heading(12)).foregroundColor(.adlText)
                        Text("· últimas 120 linhas").font(ADLFont.body(11)).foregroundColor(.adlDim)
                        Spacer()
                        if center.explainMasked > 0 {
                            Label("\(center.explainMasked) segredo(s) mascarado(s) antes do envio", systemImage: "lock.shield")
                                .font(ADLFont.body(11)).foregroundColor(.adlDim)
                        }
                    }
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(12)
                    .background(Color.adlPanel)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
                HStack {
                    Text("O texto vai só ao provedor de IA configurado em Ajustes. Tokens e senhas óbvios são mascarados; confira a tela antes se houver dados sensíveis.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    if let text = center.explainResult {
                        Button("Copiar") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                            state.flash("Explicação copiada")
                        }.buttonStyle(ADLButtonStyle(prominent: false))
                    }
                    Button("Explicar de novo") { center.explain(state) }
                        .buttonStyle(ADLButtonStyle())
                        .disabled(center.explainBusy)
                        .opacity(center.explainBusy ? 0.5 : 1)
                }
            }
            .padding(16)
        }
        .background(Color.adlBG)
        .peepSheet(680, 520)
        .onDisappear { center.cancelExplain() }
    }

    @ViewBuilder private var content: some View {
        if center.explainBusy {
            VStack(spacing: 10) {
                ProgressView().controlSize(.regular)
                Text("Lendo o terminal e perguntando à IA…").font(ADLFont.body(12)).foregroundColor(.adlDim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = center.explainError {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.adlTerracotta)
                Text(error).font(ADLFont.body(13)).foregroundColor(.adlText).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if let text = center.explainResult {
            ScrollView {
                Text(Self.render(text))
                    .font(ADLFont.body(13)).foregroundColor(.adlText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Markdown simples da resposta (negrito, código); se falhar, texto puro.
    private static func render(_ text: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: opts)) ?? AttributedString(text)
    }
}
