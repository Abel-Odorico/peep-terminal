import SwiftUI
import AppKit

/// Identidade visual dos snippets: paleta, catálogo de ícones/emojis e o ícone automático.
/// Quem não escolhe nada recebe um ícone e uma cor coerentes com o comando (git, docker, ssh…).
enum SnippetStyle {
    struct Swatch: Identifiable {
        let key: String
        let name: String
        let hex: UInt32
        var id: String { key }
        var color: Color { Color(hex: hex) }
    }

    static let swatches: [Swatch] = [
        Swatch(key: "terracota", name: "Terracota", hex: 0xD0674F),
        Swatch(key: "ouro",      name: "Ouro",      hex: 0xBF8F2E),
        Swatch(key: "verde",     name: "Verde",     hex: 0x3F9D67),
        Swatch(key: "ciano",     name: "Ciano",     hex: 0x2A9DB0),
        Swatch(key: "azul",      name: "Azul",      hex: 0x4F7BE0),
        Swatch(key: "roxo",      name: "Roxo",      hex: 0x8A63D2),
        Swatch(key: "rosa",      name: "Rosa",      hex: 0xD2638F),
        Swatch(key: "grafite",   name: "Grafite",   hex: 0x6E7781),
    ]

    private static func swatch(key: String) -> Swatch? { swatches.first { $0.key == key } }

    /// Cor automática por tag conhecida; o resto cai num hash estável (não muda entre aberturas do app).
    private static let tagColors: [String: String] = [
        "git": "verde", "node": "verde", "docker": "azul", "rede": "azul", "tmux": "roxo", "agentes": "roxo",
        "abrir": "ciano", "dev": "ciano", "encerrar": "terracota", "ssh": "ouro", "vps": "ouro", "sistema": "grafite",
    ]

    static func swatch(for sn: Snippet) -> Swatch {
        if let k = sn.color, let s = swatch(key: k) { return s }
        let words = keywords(of: sn)
        for w in words { if let k = tagColors[w], let s = swatch(key: k) { return s } }
        let seed = (sn.tags?.first ?? sn.title)
        var h: UInt32 = 5381
        for b in seed.utf8 { h = (h &* 33) &+ UInt32(b) }
        return swatches[Int(h % UInt32(swatches.count))]
    }

    // MARK: Ícone automático
    private static let iconRules: [(keys: [String], symbol: String)] = [
        (["vps", "servidor", "server", "hostinger"], "server.rack"),
        (["git", "branch", "commit"], "arrow.triangle.branch"),
        (["docker", "container", "compose"], "shippingbox.fill"),
        (["tmux"], "rectangle.split.3x1.fill"),
        (["ssh", "scp", "sftp"], "lock.shield.fill"),
        (["npm", "node", "yarn", "pnpm", "bun"], "hexagon.fill"),
        (["python", "python3", "pip", "pip3"], "chevron.left.forwardslash.chevron.right"),
        (["kill", "pkill", "killall", "encerrar", "parar"], "xmark.octagon.fill"),
        (["lsof", "porta", "rede", "curl", "ping", "wget", "network"], "network"),
        (["claude", "agentes", "gpt", "codex"], "sparkles"),
        (["open", "abrir", "code"], "arrow.up.forward.app.fill"),
        (["brew", "install", "instalar", "update"], "arrow.down.circle.fill"),
        (["rm", "excluir", "apagar", "limpar"], "trash.fill"),
        (["du", "df", "sistema", "disco"], "internaldrive.fill"),
        (["cd", "ls", "pasta", "find"], "folder.fill"),
        (["test", "testes", "pytest", "jest"], "testtube.2"),
        (["deploy", "release", "publicar"], "paperplane.fill"),
        (["log", "logs", "tail"], "text.alignleft"),
    ]

    /// Palavras que descrevem o snippet: tags primeiro, depois a primeira palavra do comando, depois o título.
    private static func keywords(of sn: Snippet) -> [String] {
        func split(_ s: String) -> [String] {
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let first = sn.body.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .whitespaces).first ?? ""
        return (sn.tags ?? []).flatMap(split) + split(first) + split(sn.title)
    }

    static func autoSymbol(for sn: Snippet) -> String {
        let words = keywords(of: sn)
        for w in words { if let r = iconRules.first(where: { $0.keys.contains(w) }) { return r.symbol } }
        return "terminal.fill"
    }

    /// Ícone que de fato aparece (escolhido, ou automático). Ignora nomes que o macOS não conhece.
    static func symbol(for sn: Snippet) -> String {
        if let i = sn.icon, NSImage(systemSymbolName: i, accessibilityDescription: nil) != nil { return i }
        return autoSymbol(for: sn)
    }

    // MARK: Catálogos para o seletor
    static let icons: [String] = [
        "terminal.fill", "chevron.left.forwardslash.chevron.right", "curlybraces", "command", "bolt.fill", "flame.fill",
        "hammer.fill", "wrench.and.screwdriver.fill", "gearshape.fill", "shippingbox.fill", "externaldrive.fill",
        "internaldrive.fill", "server.rack", "network", "globe", "cloud.fill", "lock.shield.fill", "key.fill",
        "folder.fill", "doc.text.fill", "trash.fill", "xmark.octagon.fill", "arrow.triangle.branch",
        "arrow.triangle.merge", "arrow.triangle.2.circlepath", "arrow.clockwise", "arrow.down.circle.fill",
        "arrow.up.circle.fill", "arrow.up.forward.app.fill", "play.fill", "stop.fill", "sparkles", "wand.and.stars",
        "cpu.fill", "memorychip.fill", "ladybug.fill", "magnifyingglass", "eye.fill", "bell.fill", "bookmark.fill",
        "star.fill", "heart.fill", "tag.fill", "paperplane.fill", "link", "antenna.radiowaves.left.and.right",
        "wifi", "shield.fill", "checkmark.seal.fill", "exclamationmark.triangle.fill", "text.alignleft",
        "list.bullet", "square.stack.3d.up.fill", "cube.fill", "leaf.fill", "hare.fill", "clock.fill", "calendar",
        "testtube.2", "hexagon.fill", "rectangle.split.3x1.fill", "square.grid.2x2.fill", "doc.on.clipboard.fill",
        "tray.full.fill", "photo.fill", "mic.fill", "camera.fill", "house.fill", "person.fill",
    ].filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }

    static let emojis: [String] = [
        "🚀", "⚡️", "🔥", "🛠️", "🔧", "⚙️", "📦", "🐳", "🌿", "🔀", "✅", "❌", "⛔", "🛑", "💥", "🧹",
        "🔄", "↩️", "📂", "📁", "📜", "📝", "🧵", "🌐", "🔌", "🔐", "🔑", "🛡️", "🤖", "🧠", "✨", "🧪",
        "🐞", "🔍", "👀", "📡", "☁️", "💾", "🖥️", "📊", "📈", "⏱️", "🗓️", "🔔", "⭐️", "❤️", "🎯", "🏁",
        "🧰", "🧩", "🔗", "📌", "🍺", "🐍", "🟢", "🔴", "🟡", "🔵", "🧑‍💻", "🏗️",
    ]
}

// MARK: - Trechos do comando (texto e {{variáveis}})
extension Snippet {
    enum Segment {
        case text(String)
        case variable(name: String, fallback: String)
    }

    /// Divide o comando em texto comum e variáveis, na ordem original.
    var segments: [Segment] { Snippet.segments(of: body) }

    static func segments(of body: String) -> [Segment] {
        let re = Snippet.variableRegex
        let ns = body as NSString
        var out: [Segment] = [], cursor = 0
        for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > cursor { out.append(.text(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))) }
            let name = ns.substring(with: m.range(at: 1))
            let fb = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            out.append(.variable(name: name, fallback: fb))
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out.append(.text(ns.substring(from: cursor))) }
        return out
    }
}

// MARK: - Ícone do snippet
/// Quadrado com o emoji ou o símbolo, tingido pela cor do snippet.
struct SnippetGlyph: View {
    let sn: Snippet
    var size: CGFloat = 34

    var body: some View {
        let sw = SnippetStyle.swatch(for: sn)
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [sw.color.opacity(0.24), sw.color.opacity(0.10)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.stroke(sw.color.opacity(0.35), lineWidth: 1)
            if let e = sn.emoji, !e.isEmpty {
                Text(e).font(.system(size: size * 0.5))
            } else {
                Image(systemName: SnippetStyle.symbol(for: sn))
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundColor(sw.color)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Quebra de linha para chips
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > maxW && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.width && x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Editor de comando
/// Editor de código de verdade (NSTextView): sem aspas curvas nem autocorreção, que quebram comandos,
/// com {{variáveis}} destacadas e inserção no cursor.
final class CodeEditorController {
    weak var textView: NSTextView?
    func insert(_ s: String) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        tv.insertText(s, replacementRange: tv.selectedRange())
    }
    /// Insere {{campo}} no cursor e já deixa "campo" selecionado para renomear.
    func insertVariable() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        let at = tv.selectedRange().location
        tv.insertText("{{campo}}", replacementRange: tv.selectedRange())
        tv.setSelectedRange(NSRange(location: at + 2, length: 5))
    }
}

enum CodeTheme {
    static let background = Color(hex: 0x141922)
    static let nsText = NSColor(hex: 0xE8E4DA)
    static let text = Color(hex: 0xE8E4DA)
    static let prompt = Color(hex: 0x7FD6A4)
    static let variable = Color(hex: 0xF2D48A)
    static let nsVariable = NSColor(hex: 0xF2D48A)
    static let dim = Color(hex: 0x8791A3)
    static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
}

struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var controller: CodeEditorController

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.insertionPointColor = CodeTheme.nsVariable
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.string = text
        controller.textView = tv
        Coordinator.highlight(tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        controller.textView = tv
        if tv.string != text && !tv.hasMarkedText() {
            tv.string = text
            Coordinator.highlight(tv)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView, !tv.hasMarkedText() else { return }
            parent.text = tv.string
            Coordinator.highlight(tv)
        }

        static func highlight(_ tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            let base: [NSAttributedString.Key: Any] = [.font: CodeTheme.font, .foregroundColor: CodeTheme.nsText]
            storage.beginEditing()
            storage.setAttributes(base, range: full)
            if let re = try? NSRegularExpression(pattern: "\\{\\{[^}]*\\}\\}") {
                for m in re.matches(in: storage.string, range: full) {
                    storage.addAttributes([.foregroundColor: CodeTheme.nsVariable,
                                           .backgroundColor: CodeTheme.nsVariable.withAlphaComponent(0.16)], range: m.range)
                }
            }
            storage.endEditing()
            tv.typingAttributes = base
        }
    }
}
