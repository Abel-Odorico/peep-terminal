import Foundation

enum LaunchCLI: String, CaseIterable, Codable, Identifiable {
    case terminal, claude, codex, gemini
    var id: String { rawValue }
    var label: String {
        switch self {
        case .terminal: return "Terminal"
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }
    /// Comando executado dentro do shell de login. `nil` = só o shell.
    var command: String? {
        switch self {
        case .terminal: return nil
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        }
    }
    var symbol: String {
        switch self {
        case .terminal: return "terminal"
        case .claude: return "sparkles"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "diamond"
        }
    }
}

/// Como a CLI é lançada. Só muda por ação humana na UI (nunca pelo socket):
/// - `acceptEdits`: grava e edita arquivos do projeto sem perguntar; comandos de shell continuam pedindo aprovação.
/// - `skipPermissions`: roda sem pedir nada (aviso forte na UI).
enum LaunchMode: String, Codable, CaseIterable {
    case normal, acceptEdits, skipPermissions

    var label: String {
        switch self { case .normal: "Pedir aprovação"; case .acceptEdits: "Aceitar edições"; case .skipPermissions: "Sem aprovações" }
    }

    func flag(for cli: LaunchCLI) -> String? {
        switch (self, cli) {
        case (.normal, _), (_, .terminal): return nil
        case (.acceptEdits, .claude): return "--permission-mode acceptEdits"
        case (.acceptEdits, .gemini): return "--approval-mode auto_edit"
        case (.acceptEdits, .codex): return nil   // o Codex já edita no workspace pelo sandbox padrão
        case (.skipPermissions, .claude): return "--dangerously-skip-permissions"
        case (.skipPermissions, .codex): return "--dangerously-bypass-approvals-and-sandbox"
        case (.skipPermissions, .gemini): return "--yolo"
        }
    }
}

enum TabKind: String, Codable { case terminal, web }
enum WorkspaceMode: String, Codable, CaseIterable { case grid, canvas }

struct TabModel: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: TabKind = .terminal
    var title: String
    var emoji: String = ""
    var colorHex: UInt32 = ADL.gold
    var cli: LaunchCLI = .terminal
    var cwd: String = NSHomeDirectory()
    var url: String = ""
    var script: String = ""      // roteiro JS (portal) executado após carregar a página
    var pinned = false
    // P1 — opcionais para o state.json antigo continuar decodificando.
    var role: String? = nil           // papel no time (peep role / planner)
    var launchMode: LaunchMode? = nil
    var model: String? = nil          // modelo passado à CLI (--model / -m)
    var teamNoteID: UUID? = nil       // nota que montou este agente (re-orquestrar sem duplicar)
    var teamLeader: Bool? = nil       // líder do time da nota (não depende do emoji, que o usuário edita)
    var autoApprove: Bool? = nil      // modo Automático: aprova sozinho o que não é perigoso (ver DangerRules)
    var persistent: Bool? = nil       // sessão tmux que sobrevive à queda do app (nil = padrão das Configurações)

    var shortID: String { String(id.uuidString.prefix(6)).lowercased() }
    var displayTitle: String { emoji.isEmpty ? title : "\(emoji) \(title)" }
}

struct CanvasNode: Identifiable, Codable, Hashable {
    enum Kind: String, Codable { case tab, note, link, folder, file }
    var id = UUID()
    var kind: Kind
    var tabID: UUID? = nil
    var x: Double
    var y: Double
    var w: Double = 520
    var h: Double = 340
    var text: String = ""          // nota, URL, caminho de pasta ou de arquivo
    var colorHex: UInt32 = ADL.gold
    var cli: LaunchCLI = .claude   // CLI do líder ao acionar ▶ numa nota
    var fontSize: Double? = nil    // fonte só deste terminal no canvas (nil = global)
}

struct Cable: Identifiable, Codable, Hashable {
    var id = UUID()
    var from: UUID   // id do CanvasNode
    var to: UUID
}

struct Workspace: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var mode: WorkspaceMode = .grid
    var tabs: [TabModel] = []
    var selectedTab: UUID? = nil
    var gridColumns: Int = 0         // 0 = automático
    var nodes: [CanvasNode] = []
    var cables: [Cable] = []
    var panX: Double = 0
    var panY: Double = 0
    var zoom: Double = 1
    // P3 — grade N×M (opcionais para o state.json antigo continuar abrindo).
    var gridRows: Int? = nil              // nil = automático pelas colunas
    var colFractions: [Double]? = nil     // proporção de cada coluna
    var rowFractions: [Double]? = nil     // proporção de cada linha
    var gridSpans: [GridSpan]? = nil      // células mescladas
}

struct Snippet: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var body: String
    // Opcionais: o state.json antigo continua abrindo.
    var emoji: String? = nil
    var tags: [String]? = nil
    var note: String? = nil         // para que serve / quando usar
    var uses: Int? = nil
    var lastUsed: Date? = nil
    var icon: String? = nil         // nome de um SF Symbol (vale quando não há emoji)
    var color: String? = nil        // chave da paleta em SnippetStyle (nil = automática)
    var pinned: Bool? = nil         // fixado no topo da lista

    /// Compilada uma vez: a lista de snippets usa isto a cada redesenho.
    static let variableRegex = try! NSRegularExpression(pattern: "\\{\\{\\s*([A-Za-z0-9_\\-]+)\\s*(?::([^}]*))?\\}\\}")

    /// Variáveis no formato {{nome}} (ou {{nome:padrão}}), na ordem em que aparecem.
    var variables: [(name: String, fallback: String)] {
        let re = Snippet.variableRegex
        var seen = Set<String>(), out: [(String, String)] = []
        for m in re.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let r = Range(m.range(at: 1), in: body) else { continue }
            let name = String(body[r])
            let fb = Range(m.range(at: 2), in: body).map { String(body[$0]) } ?? ""
            if seen.insert(name).inserted { out.append((name, fb)) }
        }
        return out
    }

    func filled(_ values: [String: String]) -> String {
        let re = Snippet.variableRegex
        var out = body
        for m in re.matches(in: body, range: NSRange(body.startIndex..., in: body)).reversed() {
            guard let whole = Range(m.range, in: out), let nr = Range(m.range(at: 1), in: body) else { continue }
            let name = String(body[nr])
            let fb = Range(m.range(at: 2), in: body).map { String(body[$0]) } ?? ""
            let v = values[name].flatMap { $0.isEmpty ? nil : $0 } ?? fb
            out.replaceSubrange(whole, with: v)
        }
        return out
    }
}

struct Bookmark: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var target: String      // URL ou caminho de pasta
    var isFolder: Bool
    var script: String = ""  // portal: JS executado ao abrir
}

struct Snapshot: Codable {
    var workspaces: [Workspace]
    var selected: UUID
    var snippets: [Snippet]
    var bookmarks: [Bookmark]
}

// MARK: Leitura tolerante do state.json
// Campo ausente ou inválido (versão antiga, valor desconhecido) vira o padrão em vez de derrubar o estado inteiro.
private extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ key: Key, _ fallback: T) -> T { ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
    func soft<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
}

extension TabModel {
    private enum CodingKeys: String, CodingKey {
        case id, kind, title, emoji, colorHex, cli, cwd, url, script, pinned, role, launchMode, model, teamNoteID, teamLeader, persistent, autoApprove
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(title: c.soft(.title, "Terminal"))
        id = c.soft(.id, UUID()); kind = c.soft(.kind, .terminal); emoji = c.soft(.emoji, "")
        colorHex = c.soft(.colorHex, ADL.gold); cli = c.soft(.cli, .terminal); cwd = c.soft(.cwd, NSHomeDirectory())
        url = c.soft(.url, ""); script = c.soft(.script, ""); pinned = c.soft(.pinned, false)
        role = c.soft(.role); launchMode = c.soft(.launchMode); model = c.soft(.model)
        teamNoteID = c.soft(.teamNoteID); teamLeader = c.soft(.teamLeader); persistent = c.soft(.persistent); autoApprove = c.soft(.autoApprove)
    }
}

extension CanvasNode {
    private enum CodingKeys: String, CodingKey { case id, kind, tabID, x, y, w, h, text, colorHex, cli, fontSize }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.soft(.kind, .note), x: c.soft(.x, 40), y: c.soft(.y, 40))
        id = c.soft(.id, UUID()); tabID = c.soft(.tabID); w = c.soft(.w, 520); h = c.soft(.h, 340)
        text = c.soft(.text, ""); colorHex = c.soft(.colorHex, ADL.gold); cli = c.soft(.cli, .claude); fontSize = c.soft(.fontSize)
    }
}
