import SwiftUI

/// Região retangular da grade (célula mesclada ou slot de um painel).
struct GridSpan: Codable, Hashable {
    var col: Int
    var row: Int
    var cols: Int = 1
    var rows: Int = 1

    func contains(col c: Int, row r: Int) -> Bool {
        c >= col && c < col + cols && r >= row && r < row + rows
    }
    func intersects(_ o: GridSpan) -> Bool {
        col < o.col + o.cols && o.col < col + cols && row < o.row + o.rows && o.row < row + rows
    }
}

/// Grade já resolvida: tamanho, proporções e os slots na ordem das abas.
struct GridResolved {
    let cols: Int
    let rows: Int
    let colF: [Double]
    let rowF: [Double]
    let slots: [GridSpan]
    let owner: [[Int]]      // owner[linha][coluna] = índice do slot
}

enum GridLayout {
    static let maxSide = 6
    static let minFraction = 0.06

    /// Resolve colunas, linhas e slots para `count` abas.
    static func resolve(_ ws: Workspace, count: Int) -> GridResolved {
        let n = max(count, 1)
        var cols: Int
        if ws.gridColumns > 0 {
            // Só colunas (legado): não sobra coluna vazia. Com linhas definidas, o layout é fixo.
            cols = ws.gridRows == nil ? min(ws.gridColumns, n) : ws.gridColumns
        } else if let r = ws.gridRows, r > 0 {
            cols = max(1, Int(ceil(Double(n) / Double(r))))
        } else {
            cols = Int(ceil(sqrt(Double(n))))
        }
        cols = max(1, cols)
        var rows = max(1, ws.gridRows ?? Int(ceil(Double(n) / Double(cols))))
        let spans = valid(ws.gridSpans ?? [], cols: cols, rows: rows)
        var s = slots(cols: cols, rows: rows, spans: spans)
        // Abas a mais que slots: cresce em linhas novas.
        while s.count < count { rows += 1; s = slots(cols: cols, rows: rows, spans: spans) }
        var owner = Array(repeating: Array(repeating: 0, count: cols), count: rows)
        for (i, sl) in s.enumerated() {
            for r in sl.row..<(sl.row + sl.rows) { for c in sl.col..<(sl.col + sl.cols) { owner[r][c] = i } }
        }
        return GridResolved(cols: cols, rows: rows,
                            colF: fractions(ws.colFractions, count: cols),
                            rowF: fractions(ws.rowFractions, count: rows),
                            slots: s, owner: owner)
    }

    /// Mesclas dentro da grade, maiores que 1×1 e sem sobreposição (vale a primeira).
    static func valid(_ spans: [GridSpan], cols: Int, rows: Int) -> [GridSpan] {
        var out: [GridSpan] = []
        for sp in spans where sp.col >= 0 && sp.row >= 0 && sp.cols >= 1 && sp.rows >= 1
            && sp.col + sp.cols <= cols && sp.row + sp.rows <= rows && sp.cols * sp.rows > 1 {
            if !out.contains(where: { $0.intersects(sp) }) { out.append(sp) }
        }
        return out
    }

    /// Slots em ordem de leitura: cada mescla conta uma vez, no canto superior esquerdo.
    static func slots(cols: Int, rows: Int, spans: [GridSpan]) -> [GridSpan] {
        var out: [GridSpan] = []
        for r in 0..<rows {
            for c in 0..<cols {
                if let sp = spans.first(where: { $0.contains(col: c, row: r) }) {
                    if sp.col == c && sp.row == r { out.append(sp) }
                } else {
                    out.append(GridSpan(col: c, row: r))
                }
            }
        }
        return out
    }

    /// Proporções normalizadas; faltando valores (linha nova), completa com a média.
    static func fractions(_ f: [Double]?, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        var v = (f ?? []).prefix(count).map { max($0, minFraction) }
        let avg = v.isEmpty ? 1 : v.reduce(0, +) / Double(v.count)
        while v.count < count { v.append(avg) }
        let sum = v.reduce(0, +)
        return v.map { $0 / sum }
    }

    /// Move a costura entre `i-1` e `i` em `delta` (fração do total), respeitando o mínimo.
    static func moveSeam(_ f: [Double], at i: Int, delta: Double) -> [Double] {
        guard i > 0, i < f.count else { return f }
        var v = f
        let pair = v[i - 1] + v[i]
        let a = min(max(v[i - 1] + delta, minFraction), pair - minFraction)
        v[i - 1] = a
        v[i] = pair - a
        return v
    }

    /// Posição (início) e tamanho de cada trilho, com `gap` entre eles e nas bordas.
    static func tracks(_ f: [Double], total: CGFloat, gap: CGFloat) -> [(start: CGFloat, size: CGFloat)] {
        let avail = max(0, total - gap * CGFloat(f.count + 1))
        var x = gap
        return f.map { fr in
            let s = avail * CGFloat(fr)
            defer { x += s + gap }
            return (x, s)
        }
    }
}

/// Operações de grade compartilhadas pela barra de abas, pela grade e pelo editor.
@MainActor
enum GridOps {
    static let dragPrefix = "peep-tab:"

    static func payload(_ id: UUID) -> String { dragPrefix + id.uuidString }

    static func tabID(from payload: String) -> UUID? {
        guard payload.hasPrefix(dragPrefix) else { return nil }
        return UUID(uuidString: String(payload.dropFirst(dragPrefix.count)))
    }

    /// Troca duas abas de lugar (a ordem das abas define o slot na grade).
    @discardableResult
    static func swap(_ state: AppState, _ a: UUID, _ b: UUID) -> Bool {
        guard a != b else { return false }
        var ok = false
        state.mutateCurrent { ws in
            guard let i = ws.tabs.firstIndex(where: { $0.id == a }),
                  let j = ws.tabs.firstIndex(where: { $0.id == b }) else { return }
            ws.tabs.swapAt(i, j); ok = true
        }
        return ok
    }

    /// Leva a aba para o slot `index` (slot vazio = vai para o fim).
    @discardableResult
    static func move(_ state: AppState, _ id: UUID, toSlot index: Int) -> Bool {
        var ok = false
        state.mutateCurrent { ws in
            guard let i = ws.tabs.firstIndex(where: { $0.id == id }) else { return }
            let t = ws.tabs.remove(at: i)
            ws.tabs.insert(t, at: min(index, ws.tabs.count)); ok = true
        }
        return ok
    }

    /// Aplica um layout fixo (colunas × linhas), zerando proporções e mesclas.
    static func apply(_ state: AppState, cols: Int, rows: Int?) {
        state.mutateCurrent { ws in
            ws.gridColumns = cols
            ws.gridRows = rows
            ws.colFractions = nil
            ws.rowFractions = nil
            ws.gridSpans = nil
        }
    }

    static func apply(_ state: AppState, template t: GridTemplate) {
        state.mutateCurrent { ws in
            ws.gridColumns = t.cols
            ws.gridRows = t.rows
            ws.colFractions = t.colFractions
            ws.rowFractions = t.rowFractions
            ws.gridSpans = t.spans
        }
    }
}

/// Layout salvo pelo usuário (nome + emoji), aplicável em qualquer workspace.
struct GridTemplate: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String
    var cols: Int
    var rows: Int
    var colFractions: [Double]?
    var rowFractions: [Double]?
    var spans: [GridSpan]?
}

/// Templates ficam em UserDefaults: valem para todos os workspaces.
final class GridTemplateStore: ObservableObject {
    static let shared = GridTemplateStore()
    private let key = "peep.gridTemplates"
    @Published private(set) var templates: [GridTemplate] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([GridTemplate].self, from: d) { templates = list }
    }

    func add(_ t: GridTemplate) { templates.append(t); save() }
    func remove(_ id: UUID) { templates.removeAll { $0.id == id }; save() }

    private func save() {
        if let d = try? JSONEncoder().encode(templates) { UserDefaults.standard.set(d, forKey: key) }
    }
}
