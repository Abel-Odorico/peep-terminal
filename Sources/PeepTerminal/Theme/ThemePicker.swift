import SwiftUI

/// Escolha do tema com prévia: cada cartão é uma miniatura da janela naquele tema.
struct ThemePickerView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var center = ThemeCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "06", title: "Temas")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Cada tema muda a interface inteira e o terminal junto. A troca é na hora e vale para todos os terminais abertos.")
                        .font(ADLFont.body(12)).foregroundColor(.adlDim)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 12)], spacing: 12) {
                        ForEach(AppTheme.all) { t in
                            ThemeCard(theme: t, selected: center.themeID == t.id) { center.apply(t, state: state) }
                        }
                    }
                }
                .padding(18)
            }
        }
        .background(Color.adlBG)
        .id(center.themeID)   // redesenha o próprio sheet na troca
    }
}

private struct ThemeCard: View {
    let theme: AppTheme
    let selected: Bool
    let action: () -> Void
    @PState private var hovering = false

    private var p: AppTheme.Palette { theme.preview }
    private var term: TerminalTheme { TerminalTheme.theme(id: theme.terminalID) }
    private func c(_ hex: UInt32) -> Color { Color(hex: hex) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                miniature
                HStack(alignment: .firstTextBaseline) {
                    Text(theme.name).font(ADLFont.heading(13)).foregroundColor(c(p.text))
                    if theme.isDark == nil {
                        Text("CLARO/ESCURO").font(ADLFont.label(8)).tracking(0.8).foregroundColor(c(p.dim))
                    }
                    Spacer()
                    if selected {
                        Label("Em uso", systemImage: "checkmark.circle.fill")
                            .font(ADLFont.label(10)).foregroundColor(c(p.signature))
                    }
                }
                Text(theme.tagline).font(ADLFont.body(10.5)).foregroundColor(c(p.dim))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    ForEach([p.bg, p.panel2, p.accent, p.signature, p.muted, p.text], id: \.self) { hex in
                        Circle().fill(c(hex)).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(c(p.stroke)))
                    }
                }
            }
            .padding(10)
            .background(c(p.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? c(p.signature) : (hovering ? c(p.accent).opacity(0.7) : c(p.stroke)),
                        lineWidth: selected ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    /// Janela em miniatura: barra lateral, abas, botão de ação e um terminal com cores ANSI do esquema.
    private var miniature: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(c(p.signature)).frame(width: 14, height: 14)
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(c(i == 0 ? p.panel2 : p.panel)).frame(height: 8)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1).fill(c(i == 0 ? p.text : p.dim)).frame(width: 26, height: 2).padding(.leading, 4)
                        }
                }
                Spacer()
                RoundedRectangle(cornerRadius: 3).fill(c(p.accent)).frame(height: 12)
                    .overlay(RoundedRectangle(cornerRadius: 1).fill(c(p.onAccent)).frame(width: 22, height: 2))
            }
            .padding(7)
            .frame(width: 56)
            .background(c(p.panel))
            Rectangle().fill(c(p.stroke)).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Capsule().fill(c(p.panel2)).frame(width: 34, height: 8)
                    Capsule().fill(c(p.panel)).frame(width: 28, height: 8)
                    Spacer()
                    Circle().fill(c(p.signature)).frame(width: 6, height: 6)
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(c(p.panel))
                Rectangle().fill(c(p.stroke)).frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    line([(term.ansi[2], 10), (term.foreground, 40)])
                    line([(term.ansi[4], 18), (term.ansi[3], 24), (term.foreground, 14)])
                    line([(term.ansi[1], 30), (term.ansi[8], 30)])
                    line([(term.ansi[5], 16), (term.ansi[6], 34)])
                    HStack(spacing: 3) {
                        line([(term.ansi[2], 8)])
                        Rectangle().fill(c(term.cursor)).frame(width: 5, height: 8)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(c(term.background))
            }
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(c(p.stroke)))
    }

    private func line(_ parts: [(UInt32, CGFloat)]) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                RoundedRectangle(cornerRadius: 1).fill(c(part.0)).frame(width: part.1, height: 3)
            }
        }
    }
}
