import SwiftUI
import AppKit
import WebKit
import class SwiftTerm.TerminalView

/// Canvas infinito: nós livres (terminais, notas, links, pastas, arquivos), cabos, pan e zoom.
struct CanvasView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    let wsID: UUID

    @PState private var panDrag: CGSize = .zero
    @PState private var pinch: CGFloat = 1
    @PState private var dragging: [UUID: CGSize] = [:]
    @PState private var resizing: [UUID: CGSize] = [:]
    @PState private var connecting: (from: UUID, point: CGPoint)? = nil
    @PState private var hovering = false
    @PState private var monitor: Any?
    @PState private var viewSize: CGSize = .zero
    @PState private var hover = CanvasHover()   // referência fixa: o mouse só redesenha as tesouras
    @PState private var snapshots = NodeSnapshots()  // fotos dos terminais na visão de cima

    private static let zoomRange: ClosedRange<CGFloat> = 0.4...2.0

    private var ws: Workspace { state.workspaces.first { $0.id == wsID } ?? state.currentWorkspace }
    private var zoom: CGFloat { min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, CGFloat(ws.zoom) * pinch)) }
    /// Visão de cima: com zoom abaixo de 50%, terminais inativos viram imagem estática.
    private var birdsEye: Bool { zoom < 0.5 }
    private var pan: CGPoint { CGPoint(x: CGFloat(ws.panX) + panDrag.width, y: CGFloat(ws.panY) + panDrag.height) }

    // MARK: Geometria
    private func rect(_ n: CanvasNode) -> CGRect {
        let d = dragging[n.id] ?? .zero
        let r = resizing[n.id] ?? .zero
        let z = zoom
        return CGRect(x: CGFloat(n.x) * z + pan.x + d.width,
                      y: CGFloat(n.y) * z + pan.y + d.height,
                      width: max(220, CGFloat(n.w) * z + r.width),
                      height: max(140, CGFloat(n.h) * z + r.height))
    }

    private func updateNode(_ id: UUID, _ body: @escaping (inout CanvasNode) -> Void) {
        state.mutateWorkspace(wsID) { ws in
            if let i = ws.nodes.firstIndex(where: { $0.id == id }) { body(&ws.nodes[i]) }
        }
    }

    private func setZoom(_ new: CGFloat, around c: CGPoint) {
        let old = CGFloat(ws.zoom)
        let z = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, new))
        state.mutateWorkspace(wsID) { ws in
            ws.panX = Double(c.x - (c.x - CGFloat(ws.panX)) * (z / old))
            ws.panY = Double(c.y - (c.y - CGFloat(ws.panY)) * (z / old))
            ws.zoom = Double(z)
        }
    }

    private var center: CGPoint { CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) }
    private var canvasCenter: CGPoint {
        CGPoint(x: (center.x - pan.x) / zoom, y: (center.y - pan.y) / zoom)
    }

    private var darkDots: Bool {
        switch settings.canvasGrid { case "light": return false; case "dark": return true; default: return scheme == .dark }
    }
    private var canvasBG: Color {
        switch settings.canvasGrid { case "light": return .adlWarmWhite; case "dark": return .adlBlue; default: return .adlBG }
    }

    // MARK: Corpo
    var body: some View {
        GeometryReader { geo in
            layers
            .coordinateSpace(name: "canvas")
            .clipped()
            .modifier(CanvasLifecycle(onAppear: { viewSize = geo.size; installMonitor(); DispatchQueue.main.async { applyNodeFonts(wsID) } },
                                      onDisappear: canvasDisappeared))
            .onChange(of: geo.size) { _, s in viewSize = s }
            .onChange(of: wsID) { old, new in resetNodeFonts(old); applyNodeFonts(new) }
            .onChange(of: settingsKey) { _, _ in DispatchQueue.main.async { applyNodeFonts(wsID) } }
            .onChange(of: birdsEye) { _, on in if !on { snapshots.clear() } }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    if !hovering { hovering = true }
                    hover.point = p
                case .ended:
                    hovering = false; hover.point = nil
                }
            }
            .onDrop(of: [.fileURL, .url], isTargeted: nil) { providers, loc in
                let o = CGPoint(x: (loc.x - pan.x) / zoom, y: (loc.y - pan.y) / zoom)
                return CanvasDrop.load(providers, at: o) { n in state.mutateWorkspace(wsID) { $0.nodes.append(n) } }
            }
            .gesture(MagnifyGesture()
                .onChanged { pinch = $0.magnification }
                .onEnded { v in
                    let target = CGFloat(ws.zoom) * v.magnification
                    pinch = 1
                    setZoom(target, around: center)
                })
        }
    }

    /// Camadas: fundo, pontos, cabos, nós, tesouras e barra.
    private var layers: some View {
        ZStack(alignment: .topLeading) {
            canvasBG

            dotGrid   // grade de pontos

            // Fundo clicável: arrastar = pan
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { panDrag = $0.translation }
                    .onEnded { v in
                        state.mutateWorkspace(wsID) { ws in
                            ws.panX += Double(v.translation.width); ws.panY += Double(v.translation.height)
                        }
                        panDrag = .zero
                    })

            // Cabos e pulsos (camada própria: eventos do barramento não redesenham os nós)
            let segs = cableSegs
            CableLayer(cables: segs, preview: connectingLine)

            ForEach(ws.nodes) { node in nodeView(node) }

            // Tesoura no meio do cabo, só com o mouse perto
            CableCutters(hover: hover, cables: segs) { id in
                state.mutateWorkspace(wsID) { $0.cables.removeAll { $0.id == id } }
            }

            toolbar.padding(10)
        }
    }

    // MARK: Grade de pontos
    private var dotGrid: some View {
        let step: CGFloat = 32 * zoom
        let origin = CGPoint(x: pan.x.truncatingRemainder(dividingBy: step), y: pan.y.truncatingRemainder(dividingBy: step))
        let color: Color = (darkDots ? Color.adlSand : Color.adlBlue).opacity(0.18)
        return Canvas { ctx, size in
            var x: CGFloat = origin.x
            while x < size.width {
                var y: CGFloat = origin.y
                while y < size.height {
                    let dot = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                    ctx.fill(Path(ellipseIn: dot), with: .color(color))
                    y += step
                }
                x += step
            }
        }
        .allowsHitTesting(false)
    }

    /// Fonte, família e tema: applyAppearance reseta a fonte global, então reaplica a dos nós logo depois.
    private var settingsKey: String { "\(settings.fontName)|\(settings.fontSize)|\(settings.themeID)" }

    private func canvasDisappeared() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        resetNodeFonts(wsID)   // fora do canvas vale a fonte global
    }

    // MARK: Cabos
    private var cableSegs: [CableSeg] {
        let byID = Dictionary(ws.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let short: (CanvasNode) -> String? = { n in n.tabID.flatMap { state.tab($0)?.shortID } }
        return ws.cables.compactMap { c in
            guard let a = byID[c.from], let b = byID[c.to] else { return nil }
            return CableSeg(id: c.id, a: rect(a), b: rect(b), fromShort: short(a), toShort: short(b))
        }
    }

    private var connectingLine: (CGPoint, CGPoint)? {
        guard let c = connecting, let a = ws.nodes.first(where: { $0.id == c.from }) else { return nil }
        let r = rect(a)
        return (CGPoint(x: r.maxX, y: r.minY + 8), c.point)
    }

    // MARK: Nós
    @ViewBuilder
    private func nodeView(_ node: CanvasNode) -> some View {
        let r = rect(node)
        VStack(spacing: 0) {
            grip(node)
            Group {
                switch node.kind {
                case .tab:
                    if let id = node.tabID, let tab = state.tab(id) {
                        if birdsEye, ws.selectedTab != id, tab.kind == .terminal,
                           let s = state.sessions[id], let img = snapshots.image(for: s) {
                            SnapshotBody(image: img, background: Color(nsColor: NSColor(hex: settings.theme.background)))
                                .contentShape(Rectangle())
                                .onTapGesture { activate(node) }
                        } else {
                            PaneView(tab: tab, selected: ws.selectedTab == id)
                                .onAppear {
                                    // Sessão nova: aplica a fonte do nó assim que existir.
                                    guard node.fontSize != nil else { return }
                                    DispatchQueue.main.async { applyFont(node) }
                                }
                        }
                    } else {
                        Color.clear
                    }
                case .note: noteBody(node)
                case .link: linkBody(node)
                case .folder: folderBody(node)
                case .file: FileNodeBody(path: node.text)
                }
            }
        }
        .frame(width: r.width, height: r.height)
        .overlay(alignment: .bottomTrailing) { resizeHandle(node) }
        .offset(x: r.minX, y: r.minY)
    }

    private func grip(_ node: CanvasNode) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundColor(.adlDim)
            if node.kind == .tab, let id = node.tabID, let tab = state.tab(id) { TabNodeBadges(tab: tab) }
            Spacer()
            if node.kind == .tab, let id = node.tabID, state.tab(id)?.kind == .terminal { fontButtons(node) }
            Button {
                state.mutateWorkspace(wsID) { ws in
                    ws.nodes.removeAll { $0.id == node.id }
                    ws.cables.removeAll { $0.from == node.id || $0.to == node.id }
                }
                if node.kind == .tab, let id = node.tabID { state.closeTab(id) }
            } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .buttonStyle(.plain).foregroundColor(.adlDim)
            // Porta de cabo: arraste até outro nó
            Circle().fill(Color.adlGold).frame(width: 11, height: 11)
                .overlay(Circle().stroke(Color.adlBG, lineWidth: 2))
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                    .onChanged { connecting = (node.id, $0.location) }
                    .onEnded { v in
                        connecting = nil
                        if let target = ws.nodes.first(where: { $0.id != node.id && rect($0).contains(v.location) }) {
                            state.mutateWorkspace(wsID) { ws in
                                if !ws.cables.contains(where: { $0.from == node.id && $0.to == target.id }) {
                                    ws.cables.append(Cable(from: node.id, to: target.id))
                                }
                            }
                        }
                    })
                .help("Arraste até outro nó para criar um cabo")
        }
        .padding(.horizontal, 8).frame(height: 18)
        .background(Color.adlPanel2.opacity(0.9))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { activate(node) }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
            .onChanged { dragging[node.id] = $0.translation }
            .onEnded { v in
                let z = zoom
                updateNode(node.id) { n in n.x += Double(v.translation.width / z); n.y += Double(v.translation.height / z) }
                dragging[node.id] = nil
            })
    }

    // MARK: Fonte por nó e ativação
    private func fontButtons(_ node: CanvasNode) -> some View {
        let cur = node.fontSize ?? settings.fontSize
        return HStack(spacing: 6) {
            Button { bumpFont(node, -1) } label: { Text("A−").font(.system(size: 9, weight: .bold)) }
                .disabled(cur <= NodeFont.range.lowerBound).help("Diminuir a fonte deste terminal")
            Button { bumpFont(node, 1) } label: { Text("A+").font(.system(size: 10, weight: .bold)) }
                .disabled(cur >= NodeFont.range.upperBound).help("Aumentar a fonte deste terminal")
            if node.fontSize != nil {
                Button { setFont(node, nil) } label: { Text("\(Int(cur))").font(ADLFont.label(9)) }
                    .help("Voltar à fonte global")
            }
        }
        .buttonStyle(.plain).foregroundColor(.adlDim)
    }

    private func bumpFont(_ node: CanvasNode, _ delta: Double) {
        setFont(node, NodeFont.bumped(node.fontSize ?? settings.fontSize, by: delta))
    }

    private func setFont(_ node: CanvasNode, _ size: Double?) {
        updateNode(node.id) { $0.fontSize = size }
        if let id = node.tabID, let s = state.sessions[id] { NodeFont.apply(size, to: s, settings: settings) }
    }

    private func applyFont(_ node: CanvasNode) {
        guard let id = node.tabID, let s = state.sessions[id] else { return }
        let size = state.workspaces.first { $0.id == wsID }?.nodes.first { $0.id == node.id }?.fontSize
        NodeFont.apply(size, to: s, settings: settings)
    }

    /// Fonte gravada em cada nó do workspace (só os que têm uma).
    private func applyNodeFonts(_ id: UUID) {
        guard let w = state.workspaces.first(where: { $0.id == id }) else { return }
        for n in w.nodes where n.kind == .tab && n.fontSize != nil {
            if let t = n.tabID, let s = state.sessions[t] { NodeFont.apply(n.fontSize, to: s, settings: settings) }
        }
    }

    private func resetNodeFonts(_ id: UUID) {
        guard let w = state.workspaces.first(where: { $0.id == id }) else { return }
        for n in w.nodes where n.kind == .tab && n.fontSize != nil {
            if let t = n.tabID, let s = state.sessions[t] { NodeFont.apply(nil, to: s, settings: settings) }
        }
    }

    /// Clicar no cabeçalho ativa o nó (na visão de cima, volta a ser terminal ao vivo).
    private func activate(_ node: CanvasNode) {
        guard let id = node.tabID, ws.selectedTab != id else { return }
        state.mutateWorkspace(wsID) { $0.selectedTab = id }
    }

    private func resizeHandle(_ node: CanvasNode) -> some View {
        Image(systemName: "arrow.down.right").font(.system(size: 9, weight: .bold))
            .foregroundColor(.adlDim).padding(4)
            .background(Color.adlPanel2.opacity(0.9)).clipShape(Circle())
            .padding(3)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
                .onChanged { resizing[node.id] = $0.translation }
                .onEnded { v in
                    let z = zoom
                    updateNode(node.id) { n in
                        n.w = max(220 / Double(z), n.w + Double(v.translation.width / z))
                        n.h = max(140 / Double(z), n.h + Double(v.translation.height / z))
                    }
                    resizing[node.id] = nil
                })
    }

    private func noteBody(_ node: CanvasNode) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Nota").font(ADLFont.label(11))
                Spacer()
                Menu {
                    ForEach(LaunchCLI.allCases.filter { $0 != .terminal }) { cli in
                        Button(cli.label) { updateNode(node.id) { $0.cli = cli } }
                    }
                } label: { Text(node.cli.label).font(ADLFont.label(10)) }
                    .menuStyle(.borderlessButton).fixedSize()
                TeamButton(note: node, state: state)
            }
            .padding(8)
            TextEditor(text: Binding(get: { node.text }, set: { v in updateNode(node.id) { $0.text = v } }))
                .font(ADLFont.body(13)).scrollContentBackground(.hidden)
                .padding(.horizontal, 6).padding(.bottom, 6)
        }
        .foregroundColor(Color(hex: ADL.charcoal))
        .background(Color.adlSand)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
    }

    private func linkBody(_ node: CanvasNode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Link").font(ADLFont.label(11)).foregroundColor(.adlDim)
            TextField("https://…", text: Binding(get: { node.text }, set: { v in updateNode(node.id) { $0.text = v } }))
                .textFieldStyle(.roundedBorder)
            Button("Abrir no navegador do app") { state.openWeb(node.text) }
                .buttonStyle(ADLButtonStyle()).disabled(node.text.isEmpty)
            Spacer()
        }
        .padding(12).background(Color.adlPanel)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
    }

    private func folderBody(_ node: CanvasNode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pasta").font(ADLFont.label(11)).foregroundColor(.adlDim)
            TextField("/caminho/da/pasta", text: Binding(get: { node.text }, set: { v in updateNode(node.id) { $0.text = v } }))
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Terminal aqui") {
                    state.newTab(cli: .terminal, title: URL(fileURLWithPath: node.text).lastPathComponent, cwd: node.text)
                }.buttonStyle(ADLButtonStyle()).disabled(node.text.isEmpty)
                Button("Mostrar no Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: node.text)) }
                    .buttonStyle(ADLButtonStyle(prominent: false)).disabled(node.text.isEmpty)
                Button("Escolher…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                    if p.runModal() == .OK, let u = p.url { updateNode(node.id) { $0.text = u.path } }
                }.buttonStyle(ADLButtonStyle(prominent: false))
            }
            AgentHint(command: "peep folder list")
            Spacer()
        }
        .padding(12).background(Color.adlPanel)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8))
    }

    // MARK: Barra de ferramentas
    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { addNode(.note) } label: { Label("Nota", systemImage: "note.text") }
            Button { addNode(.link) } label: { Label("Link", systemImage: "link") }
            Button { addNode(.folder) } label: { Label("Pasta", systemImage: "folder") }
            Button { organize() } label: { Label("Organizar", systemImage: "square.grid.3x3") }
            Divider().frame(height: 14)
            Button { setZoom(CGFloat(ws.zoom) - 0.1, around: center) } label: { Image(systemName: "minus") }
            Text("\(Int(zoom * 100))%").font(ADLFont.label(11)).frame(width: 40)
            Button { setZoom(CGFloat(ws.zoom) + 0.1, around: center) } label: { Image(systemName: "plus") }
            Button { state.mutateWorkspace(wsID) { $0.panX = 0; $0.panY = 0; $0.zoom = 1 } } label: {
                Image(systemName: "scope")
            }.help("Recentralizar")
            Button { fitAll() } label: { Image(systemName: "viewfinder") }
                .help("Enquadrar tudo").disabled(ws.nodes.isEmpty)
        }
        .buttonStyle(.plain)
        .font(ADLFont.label(11))
        .foregroundColor(.adlText)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.adlPanel.opacity(0.95))
        .overlay(Capsule().stroke(Color.adlStroke, lineWidth: 1))
        .clipShape(Capsule())
    }

    private func addNode(_ kind: CanvasNode.Kind) {
        let c = canvasCenter
        var n = CanvasNode(kind: kind, x: Double(c.x) - 180, y: Double(c.y) - 100)
        switch kind {
        case .note: n.w = 360; n.h = 240
        case .link, .folder: n.w = 380; n.h = 170
        case .file: n.w = 380; n.h = 210
        default: break
        }
        state.mutateWorkspace(wsID) { $0.nodes.append(n) }
    }

    private func fitAll() {
        guard let f = CanvasFit.fit(ws.nodes, in: viewSize, zoomRange: Self.zoomRange) else { return }
        state.mutateWorkspace(wsID) { w in
            w.zoom = Double(f.zoom); w.panX = Double(f.pan.x); w.panY = Double(f.pan.y)
        }
    }

    private func organize() {
        state.mutateWorkspace(wsID) { ws in
            for i in ws.nodes.indices {
                ws.nodes[i].x = 40 + Double(i % 3) * 560
                ws.nodes[i].y = 40 + Double(i / 3) * 380
            }
            ws.panX = 0; ws.panY = 0; ws.zoom = 1
        }
    }

    // MARK: Rolagem do trackpad = pan; ⌘ + rolagem = zoom
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard hovering, state.currentWorkspace.id == wsID, state.zoomedTabID == nil else { return event }
            if let content = event.window?.contentView,
               var v: NSView = content.hitTest(content.convert(event.locationInWindow, from: nil)) {
                while true {
                    if v is TerminalView || v is WKWebView || v is NSScrollView || v is NSTextView { return event }
                    guard let s = v.superview else { break }
                    v = s
                }
            }
            if event.modifierFlags.contains(.command) {
                let factor = 1 + event.scrollingDeltaY * 0.01
                setZoom(CGFloat(ws.zoom) * factor, around: center)
            } else {
                state.mutateWorkspace(wsID) { ws in
                    ws.panX += Double(event.scrollingDeltaX); ws.panY += Double(event.scrollingDeltaY)
                }
            }
            return nil
        }
    }
}

/// onAppear/onDisappear à parte: alivia o type-checker do corpo do canvas.
private struct CanvasLifecycle: ViewModifier {
    let onAppear: () -> Void
    let onDisappear: () -> Void
    func body(content: Content) -> some View {
        content.onAppear(perform: onAppear).onDisappear(perform: onDisappear)
    }
}
