import SwiftUI

/// Menu em popover com as cores do tema. O `Menu` nativo desenha rótulo e seta com cor do sistema, que some
/// (claro sobre claro) nos temas claros; aqui tudo usa as cores do app.
struct PopoverMenu<Content: View>: View {
    let icon: String
    var help: String = ""
    @ViewBuilder var content: (_ close: @escaping () -> Void) -> Content
    @PState private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: icon).font(.system(size: 9, weight: .bold)).frame(width: 14, height: 20)
        }
        .buttonStyle(.plain).foregroundColor(.adlText).help(help)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) { content { open = false } }
                .padding(8).frame(minWidth: 250, alignment: .leading)
                .background(Color.adlBG)
        }
    }
}

struct PopRow: View {
    let title: String
    let symbol: String
    var destructive = false
    let close: () -> Void
    let action: () -> Void

    var body: some View {
        Button { close(); action() } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).font(ADLFont.body(12.5))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .foregroundColor(destructive ? .adlTerracotta : .adlText)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct PopDivider: View {
    var body: some View { Rectangle().fill(Color.adlStroke).frame(height: 1).padding(.vertical, 3) }
}
