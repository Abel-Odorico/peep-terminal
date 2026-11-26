import SwiftUI

// Peças visuais ADL das telas de Credenciais e Acesso remoto (só tokens Color.adl… e ADLFont).

/// Cartão: fundo de painel, borda fina e cantos suaves.
struct PanelCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.adlPanel)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.adlStroke, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Título de cartão com dica opcional.
struct CardTitle: View {
    let title: String
    var hint: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(ADLFont.heading(13)).foregroundColor(.adlText)
            if let hint { Text(hint).font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Campo com rótulo acima, no padrão ADL.
struct LabeledInput: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var secure = false
    var mono = false
    var maxWidth: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(ADLFont.label(10)).tracking(0.8).foregroundColor(.adlDim)
            Group {
                if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
            }
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 12, design: .monospaced) : ADLFont.body(13))
            .foregroundColor(.adlText)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.adlBG)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
    }
}

/// Botão-ficha com ícone (seletor de tipo, modo do túnel).
struct ChoiceChip: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(ADLFont.label(11)).lineLimit(1)
            }
            .frame(minWidth: 74).padding(.vertical, 9).padding(.horizontal, 6)
            .foregroundColor(selected ? .adlGold : .adlDim)
            .background(selected ? Color.adlPanel2 : Color.adlBG)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? Color.adlGold : Color.adlStroke, lineWidth: selected ? 1.5 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(.plain)
    }
}

/// Bolinha de estado.
struct StatusDot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 9, height: 9) }
}
