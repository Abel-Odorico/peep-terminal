import SwiftUI
import AppKit

/// Grade N×M: slots com mesclas, costuras arrastáveis e troca de posição por arrastar.
struct GridCanvas: View {
    @EnvironmentObject var state: AppState
    let ws: Workspace

    private let gap: CGFloat = 6
    // Proporções durante o arraste de uma costura (gravadas no fim).
    @PState private var liveCols: [Double]? = nil
    @PState private var liveRows: [Double]? = nil
    @PState private var dragStart: [Double]? = nil
    @PState private var dropSlot: Int? = nil

    var body: some View {
        let g = GridLayout.resolve(ws, count: ws.tabs.count)
        GeometryReader { geo in
            let cx = GridLayout.tracks(liveCols ?? g.colF, total: geo.size.width, gap: gap)
            let ry = GridLayout.tracks(liveRows ?? g.rowF, total: geo.size.height, gap: gap)
            ZStack(alignment: .topLeading) {
                // Identidade pela aba: trocar de slot não troca o terminal dentro do painel.
                let keyed = g.slots.indices.map { i in (key: i < ws.tabs.count ? ws.tabs[i].id.uuidString : "vazio-\(i)", i: i) }
                ForEach(keyed, id: \.key) { item in
                    let i = item.i, sl = g.slots[i]
                    let f = frame(sl, cx, ry)
                    cell(i, sl).frame(width: max(f.width, 120), height: max(f.height, 90))
                        .overlay {
                            if dropSlot == i {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.adlGold, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            }
                        }
                        .dropDestination(for: String.self) { items, _ in
                            dropSlot = nil
                            guard let id = items.first.flatMap(GridOps.tabID(from:)) else { return false }
                            if i < ws.tabs.count { return GridOps.swap(state, id, ws.tabs[i].id) }
                            return GridOps.move(state, id, toSlot: i)
                        } isTargeted: { on in
                            if on { dropSlot = i } else if dropSlot == i { dropSlot = nil }
                        }
                        .offset(x: f.minX, y: f.minY)
                }
                seams(g, cx, ry, size: geo.size)
            }
            .coordinateSpace(name: "grid")
        }
    }

    private func frame(_ sl: GridSpan, _ cx: [(start: CGFloat, size: CGFloat)], _ ry: [(start: CGFloat, size: CGFloat)]) -> CGRect {
        let x = cx[sl.col].start, y = ry[sl.row].start
        let lastC = cx[sl.col + sl.cols - 1], lastR = ry[sl.row + sl.rows - 1]
        return CGRect(x: x, y: y, width: lastC.start + lastC.size - x, height: lastR.start + lastR.size - y)
    }

    @ViewBuilder
    private func cell(_ i: Int, _ sl: GridSpan) -> some View {
        if i < ws.tabs.count {
            let tab = ws.tabs[i]
            PaneView(tab: tab, selected: ws.selectedTab == tab.id)
        } else {
            // Slot vazio do layout: abre um terminal novo nele.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.adlStroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .background(Color.adlPanel.opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
                .overlay {
                    Menu {
                        ForEach(LaunchCLI.allCases) { cli in
                            Button { state.newTab(cli: cli) } label: { Label(cli.label, systemImage: cli.symbol) }
                        }
                    } label: { Label("Novo terminal", systemImage: "plus") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .font(ADLFont.label(11)).foregroundColor(.adlDim)
                }
        }
    }

    // MARK: Costuras
    /// Um trecho de costura por linha (ou coluna) onde os dois lados são slots diferentes.
    @ViewBuilder
    private func seams(_ g: GridResolved, _ cx: [(start: CGFloat, size: CGFloat)], _ ry: [(start: CGFloat, size: CGFloat)], size: CGSize) -> some View {
        let hit: CGFloat = gap + 6
        ForEach(1..<max(g.cols, 1), id: \.self) { b in
            ForEach(0..<g.rows, id: \.self) { r in
                if g.owner[r][b - 1] != g.owner[r][b] {
                    SeamHandle(vertical: true)
                        .frame(width: hit, height: ry[r].size + gap)
                        .offset(x: cx[b].start - gap / 2 - hit / 2, y: ry[r].start - gap / 2)
                        .gesture(seamDrag(axis: .horizontal, index: b, base: g.colF, total: size.width, count: g.cols))
                }
            }
        }
        ForEach(1..<max(g.rows, 1), id: \.self) { b in
            ForEach(0..<g.cols, id: \.self) { c in
                if g.owner[b - 1][c] != g.owner[b][c] {
                    SeamHandle(vertical: false)
                        .frame(width: cx[c].size + gap, height: hit)
                        .offset(x: cx[c].start - gap / 2, y: ry[b].start - gap / 2 - hit / 2)
                        .gesture(seamDrag(axis: .vertical, index: b, base: g.rowF, total: size.height, count: g.rows))
                }
            }
        }
    }

    private func seamDrag(axis: Axis, index: Int, base: [Double], total: CGFloat, count: Int) -> some Gesture {
        let avail = max(1, total - gap * CGFloat(count + 1))
        return DragGesture(minimumDistance: 1, coordinateSpace: .named("grid"))
            .onChanged { v in
                if dragStart == nil { dragStart = (axis == .horizontal ? liveCols : liveRows) ?? base }
                let d = Double((axis == .horizontal ? v.translation.width : v.translation.height) / avail)
                let f = GridLayout.moveSeam(dragStart ?? base, at: index, delta: d)
                if axis == .horizontal { liveCols = f } else { liveRows = f }
            }
            .onEnded { _ in
                let wsID = ws.id
                state.mutateWorkspace(wsID) { w in
                    if axis == .horizontal, let f = liveCols { w.colFractions = f }
                    if axis == .vertical, let f = liveRows { w.rowFractions = f }
                }
                liveCols = nil; liveRows = nil; dragStart = nil
            }
    }
}

/// Faixa de arraste entre painéis: linha dourada no hover e cursor de redimensionar.
private struct SeamHandle: View {
    let vertical: Bool
    @PState private var hover = false

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
            Capsule().fill(Color.adlGold.opacity(hover ? 0.9 : 0))
                .frame(width: vertical ? 2 : nil, height: vertical ? nil : 2)
                .padding(vertical ? .vertical : .horizontal, 10)
        }
        .onHover { on in
            hover = on
            if on { (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
        }
        .help("Arraste para redimensionar")
    }
}
