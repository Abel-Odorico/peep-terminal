import SwiftUI
import AppKit

/// Preferências da barra lateral: seções recolhidas e largura (sobrevivem ao reabrir o app).
final class SidebarPrefs: ObservableObject {
    static let shared = SidebarPrefs()
    static let allIDs = ["workspaces", "files", "favorites", "agentRoster", "agents", "ai", "connections", "appearance"]
    private let d = UserDefaults.standard

    @Published var collapsed: Set<String> { didSet { d.set(Array(collapsed), forKey: "sidebarCollapsed") } }
    @Published var width: Double { didSet { d.set(width, forKey: "sidebarWidth") } }

    init() {
        collapsed = Set(d.stringArray(forKey: "sidebarCollapsed") ?? [])
        width = d.object(forKey: "sidebarWidth") as? Double ?? 252
    }

    func isOpen(_ id: String) -> Bool { !collapsed.contains(id) }
    func toggle(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }
    func collapseAll() { collapsed = Set(Self.allIDs) }
    func expandAll() { collapsed = [] }
    var allCollapsed: Bool { collapsed.count >= Self.allIDs.count }
}

/// Seção da barra lateral com cabeçalho clicável e botão + / − para expandir e recolher.
struct CollapsibleSection<Content: View>: View {
    let id: String
    let number: String
    let title: String
    var count: Int? = nil
    @ViewBuilder var content: () -> Content
    @ObservedObject private var prefs = SidebarPrefs.shared
    @PState private var hovering = false

    var body: some View {
        let open = prefs.isOpen(id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { prefs.toggle(id) }
            } label: {
                HStack(spacing: 6) {
                    Text(number).font(ADLFont.label(10)).foregroundColor(.adlGold)
                    Text(title.uppercased()).font(ADLFont.label(10)).tracking(1.2)
                        .foregroundColor(hovering ? .adlText : .adlDim)
                    if let count, count > 0 {
                        Text("\(count)").font(ADLFont.label(9)).foregroundColor(.adlDim)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.adlPanel2))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "minus" : "plus")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(hovering ? .adlGold : .adlDim)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.adlPanel2))
                }
                .padding(.vertical, 4).padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Color.adlPanel2.opacity(0.5) : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(open ? "Recolher \(title)" : "Expandir \(title)")

            if open {
                content()
                    .padding(.horizontal, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Botão de ícone pequeno e redondo usado no topo da barra lateral.
struct SidebarIconButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @PState private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .foregroundColor(hovering ? .adlGold : .adlText)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Color.adlPanel2 : Color.adlPanel2.opacity(0.5)))
        }
        .buttonStyle(.plain).help(help).onHover { hovering = $0 }
    }
}

/// Pequeno indicador numérico: "3 rodando", "tmux ligado"…
struct SidebarStat: View {
    let value: String
    let label: String
    var tint: Color = .adlText
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(ADLFont.heading(13)).foregroundColor(tint).lineLimit(1)
            Text(label).font(ADLFont.body(9.5)).foregroundColor(.adlDim).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.adlPanel2.opacity(0.7)))
    }
}

/// Alça para arrastar e mudar a largura da barra lateral (duplo clique volta ao padrão).
struct SidebarResizeHandle: View {
    @ObservedObject private var prefs = SidebarPrefs.shared
    @PState private var start: Double?
    @PState private var hovering = false
    var body: some View {
        Rectangle().fill(hovering ? Color.adlGold.opacity(0.6) : Color.adlStroke)
            .frame(width: hovering ? 2 : 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = prefs.width }
                    let base: Double = start ?? prefs.width
                    prefs.width = min(420.0, max(210.0, base + Double(g.translation.width)))
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { prefs.width = 252 }
            .help("Arraste para mudar a largura · duplo clique volta ao padrão")
    }
}
