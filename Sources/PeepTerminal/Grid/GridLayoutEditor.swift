import SwiftUI

/// Botão da barra de abas que abre o editor de layout da grade.
struct GridLayoutButton: View {
    @PState private var open = false
    var body: some View {
        Button { open.toggle() } label: { Image(systemName: "rectangle.split.3x3") }
            .buttonStyle(.plain).help("Layout da grade")
            .popover(isPresented: $open, arrowEdge: .bottom) { GridLayoutEditor() }
    }
}

/// Editor: presets, colunas × linhas, mesclar células, igualar tamanhos e templates.
struct GridLayoutEditor: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var store = GridTemplateStore.shared
    @PState private var anchor: (c: Int, r: Int)? = nil
    @PState private var selection: GridSpan? = nil
    @PState private var templateName = ""
    @PState private var templateEmoji = "🧩"

    private let emojis = ["🧩", "🚀", "🧪", "🧠", "🛠️", "📦", "🔥", "🌐", "📝", "🎛️"]
    private let presets: [(String, Int, Int?)] = [("Auto", 0, nil), ("Lado a lado", 2, 1), ("Empilhado", 1, 2),
                                                  ("2×2", 2, 2), ("3×2", 3, 2), ("3×3", 3, 3)]

    private var ws: Workspace { state.currentWorkspace }
    private var g: GridResolved { GridLayout.resolve(ws, count: ws.tabs.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Layout da grade").font(ADLFont.heading(14)).foregroundColor(.adlText)

            // Presets
            HStack(spacing: 8) {
                ForEach(presets, id: \.0) { p in
                    Button { GridOps.apply(state, cols: p.1, rows: p.2); selection = nil } label: {
                        VStack(spacing: 4) {
                            PresetIcon(cols: p.1 == 0 ? 2 : p.1, rows: p.2 ?? 2, auto: p.1 == 0)
                            Text(p.0).font(ADLFont.label(9))
                        }
                        .padding(6)
                        .background(isPreset(p.1, p.2) ? Color.adlPanel2 : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }

            // Colunas × linhas
            HStack(spacing: 16) {
                Stepper("Colunas \(g.cols)", value: Binding(get: { g.cols }, set: { setSize(cols: $0, rows: g.rows) }),
                        in: 1...GridLayout.maxSide)
                Stepper("Linhas \(g.rows)", value: Binding(get: { g.rows }, set: { setSize(cols: g.cols, rows: $0) }),
                        in: 1...GridLayout.maxSide)
            }
            .font(ADLFont.body(12))

            // Mesclar: clique numa célula e depois noutra para marcar o retângulo
            VStack(alignment: .leading, spacing: 6) {
                Text("Clique em duas células para marcar uma área").font(ADLFont.body(11)).foregroundColor(.adlDim)
                miniGrid.frame(width: 300, height: 170)
                HStack {
                    Button("Mesclar") { merge() }.buttonStyle(ADLButtonStyle())
                        .disabled((selection?.cols ?? 1) * (selection?.rows ?? 1) < 2)
                    Button("Separar") { split() }.buttonStyle(ADLButtonStyle(prominent: false))
                        .disabled(selection == nil)
                    Spacer()
                    Button("Igualar tamanhos") {
                        state.mutateCurrent { $0.colFractions = nil; $0.rowFractions = nil }
                    }.buttonStyle(.plain).font(ADLFont.label(11)).foregroundColor(.adlGold)
                }
            }

            Divider()

            // Templates
            VStack(alignment: .leading, spacing: 8) {
                Text("Templates").font(ADLFont.label(11)).foregroundColor(.adlDim)
                if store.templates.isEmpty {
                    Text("Salve o layout atual para aplicar depois com um clique.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(store.templates) { t in
                                Button { GridOps.apply(state, template: t); selection = nil } label: {
                                    Text("\(t.emoji) \(t.name)").font(ADLFont.label(11)).lineLimit(1)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(Capsule().fill(Color.adlPanel2))
                                }
                                .buttonStyle(.plain).help("\(t.cols)×\(t.rows)")
                                .contextMenu { Button("Apagar", role: .destructive) { store.remove(t.id) } }
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Menu(templateEmoji) {
                        ForEach(emojis, id: \.self) { e in Button(e) { templateEmoji = e } }
                    }.menuStyle(.borderlessButton).fixedSize()
                    TextField("Nome do template", text: $templateName).textFieldStyle(.roundedBorder)
                    Button("Salvar") { saveTemplate() }.buttonStyle(ADLButtonStyle())
                        .disabled(templateName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .foregroundColor(.adlText)
    }

    private func isPreset(_ c: Int, _ r: Int?) -> Bool {
        ws.gridColumns == c && ws.gridRows == r && (ws.gridSpans ?? []).isEmpty
    }

    // MARK: Mini grade
    private var miniGrid: some View {
        let g = self.g
        return GeometryReader { geo in
            let gap: CGFloat = 4
            let cx = GridLayout.tracks(g.colF, total: geo.size.width, gap: gap)
            let ry = GridLayout.tracks(g.rowF, total: geo.size.height, gap: gap)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.adlBG)
                // Slots (mesclas aparecem como um bloco só)
                ForEach(Array(g.slots.enumerated()), id: \.offset) { i, sl in
                    let r = rect(sl, cx, ry)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.adlPanel2)
                        .overlay(Text(i < ws.tabs.count ? ws.tabs[i].displayTitle : "")
                            .font(ADLFont.label(9)).foregroundColor(.adlDim).lineLimit(1).padding(3))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
                // Células clicáveis
                ForEach(0..<(g.rows * g.cols), id: \.self) { k in
                    let c = k % g.cols, rw = k / g.cols
                    let r = rect(GridSpan(col: c, row: rw), cx, ry)
                    Color.clear.contentShape(Rectangle())
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                        .onTapGesture { tap(c, rw) }
                }
                if let s = selection {
                    let r = rect(s, cx, ry)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.adlGold, lineWidth: 2)
                        .background(Color.adlGold.opacity(0.15))
                        .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func rect(_ sl: GridSpan, _ cx: [(start: CGFloat, size: CGFloat)], _ ry: [(start: CGFloat, size: CGFloat)]) -> CGRect {
        guard sl.col + sl.cols <= cx.count, sl.row + sl.rows <= ry.count else { return .zero }
        let x = cx[sl.col].start, y = ry[sl.row].start
        let lc = cx[sl.col + sl.cols - 1], lr = ry[sl.row + sl.rows - 1]
        return CGRect(x: x, y: y, width: lc.start + lc.size - x, height: lr.start + lr.size - y)
    }

    private func tap(_ c: Int, _ r: Int) {
        if let a = anchor {
            selection = GridSpan(col: min(a.c, c), row: min(a.r, r), cols: abs(a.c - c) + 1, rows: abs(a.r - r) + 1)
            anchor = nil
        } else {
            anchor = (c, r)
            selection = GridSpan(col: c, row: r)
        }
    }

    // MARK: Ações
    /// Fixa o tamanho atual (para mesclar e redimensionar valerem) antes de editar.
    private func pinSize(_ w: inout Workspace) {
        let g = GridLayout.resolve(w, count: w.tabs.count)
        w.gridColumns = g.cols
        w.gridRows = g.rows
    }

    private func setSize(cols: Int, rows: Int) {
        state.mutateCurrent { w in
            let oldC = GridLayout.resolve(w, count: w.tabs.count).cols
            let oldR = GridLayout.resolve(w, count: w.tabs.count).rows
            w.gridColumns = cols
            w.gridRows = rows
            if cols != oldC { w.colFractions = nil }
            if rows != oldR { w.rowFractions = nil }
            w.gridSpans = GridLayout.valid(w.gridSpans ?? [], cols: cols, rows: rows)
        }
        selection = nil; anchor = nil
    }

    private func merge() {
        guard let s = selection else { return }
        state.mutateCurrent { w in
            pinSize(&w)
            var spans = (w.gridSpans ?? []).filter { !$0.intersects(s) }
            spans.append(s)
            w.gridSpans = spans
        }
        selection = nil
    }

    private func split() {
        guard let s = selection else { return }
        state.mutateCurrent { w in
            pinSize(&w)
            w.gridSpans = (w.gridSpans ?? []).filter { !$0.intersects(s) }
        }
        selection = nil
    }

    private func saveTemplate() {
        let name = templateName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let g = self.g
        let spans = GridLayout.valid(ws.gridSpans ?? [], cols: g.cols, rows: g.rows)
        store.add(GridTemplate(name: name, emoji: templateEmoji, cols: g.cols, rows: g.rows,
                               colFractions: ws.colFractions == nil ? nil : g.colF,
                               rowFractions: ws.rowFractions == nil ? nil : g.rowF,
                               spans: spans.isEmpty ? nil : spans))
        templateName = ""
        state.flash("Template salvo: \(templateEmoji) \(name)")
    }
}

/// Miniatura de um preset.
private struct PresetIcon: View {
    let cols: Int
    let rows: Int
    var auto = false
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<cols, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5).fill(auto ? Color.adlDim.opacity(0.5) : Color.adlGold.opacity(0.8))
                    }
                }
            }
        }
        .frame(width: 30, height: 22)
        .overlay { if auto { Text("A").font(.system(size: 10, weight: .bold)).foregroundColor(.adlText) } }
    }
}
