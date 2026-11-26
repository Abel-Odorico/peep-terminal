import SwiftUI

/// Cheatsheet de atalhos (⌘/), com busca e uma aba por ferramenta.
struct ShortcutsView: View {
    @PState private var tab: ShortcutCatalog.Tool = .peep
    @PState private var query = ""

    private var filtered: [ShortcutCatalog.Group] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let groups = ShortcutCatalog.groups(for: tab)
        guard !q.isEmpty else { return groups }
        return groups.compactMap { g in
            let items = g.items.filter { $0.keys.lowercased().contains(q) || $0.action.lowercased().contains(q) }
            return items.isEmpty ? nil : ShortcutCatalog.Group(title: g.title, items: items)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProductivityHeader(number: "08", title: "Atalhos")
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Picker("", selection: $tab) {
                        ForEach(ShortcutCatalog.Tool.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundColor(.adlDim)
                        TextField("Buscar atalho", text: $query).textFieldStyle(.plain).frame(width: 170)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.adlPanel)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.adlStroke))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if filtered.isEmpty {
                            Text("Nada encontrado para \"\(query)\".").font(ADLFont.body(12)).foregroundColor(.adlDim)
                                .padding(.top, 20)
                        }
                        ForEach(filtered) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.title.uppercased()).font(ADLFont.label(10)).tracking(1.2).foregroundColor(.adlGold)
                                ForEach(group.items) { item in row(item) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                Rectangle().fill(Color.adlStroke).frame(height: 1)
                Text(ShortcutCatalog.source(for: tab))
                    .font(ADLFont.body(11)).foregroundColor(.adlDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .background(Color.adlBG)
        .peepSheet(700, 560)
    }

    private func row(_ item: ShortcutCatalog.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(item.keys)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(.adlText)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.adlPanel2)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 170, alignment: .leading)
            Text(item.action).font(ADLFont.body(12)).foregroundColor(.adlText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// Atalhos por ferramenta. Peep: conferidos nos menus do app. CLIs: só os que temos certeza,
/// escritos com nossas palavras. As CLIs mudam entre versões.
enum ShortcutCatalog {
    enum Tool: String, CaseIterable, Identifiable {
        case peep, claude, codex, gemini
        var id: String { rawValue }
        var label: String {
            switch self {
            case .peep: return "Peep"
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            case .gemini: return "Gemini CLI"
            }
        }
    }

    struct Item: Identifiable {
        let keys: String
        let action: String
        var id: String { keys + action }
    }

    struct Group: Identifiable {
        let title: String
        let items: [Item]
        var id: String { title }
    }

    private static func g(_ title: String, _ items: [(String, String)]) -> Group {
        Group(title: title, items: items.map { Item(keys: $0.0, action: $0.1) })
    }

    static func groups(for tool: Tool) -> [Group] {
        switch tool {
        case .peep: return peep
        case .claude: return claude
        case .codex: return codex
        case .gemini: return gemini
        }
    }

    static func source(for tool: Tool) -> String {
        switch tool {
        case .peep:
            return "Fonte: menus do Peep Terminal (Arquivo, Peep e Editar). Os atalhos do canvas dependem de onde o ponteiro está."
        case .claude:
            return "Fonte: uso da TUI do Claude Code e `claude --help` (conferido na versão 2.1.312). Os atalhos das CLIs mudam entre versões; em caso de dúvida, rode /help dentro do Claude Code."
        case .codex:
            return "Fonte: uso da TUI do Codex e `codex --help` (conferido na versão 0.165.0). Os atalhos das CLIs mudam entre versões; a TUI mostra as teclas válidas no rodapé."
        case .gemini:
            return "Fonte: uso do Gemini CLI. Não conferido neste Mac (o `gemini` não está instalado). Os atalhos das CLIs mudam entre versões; rode /help dentro do Gemini CLI."
        }
    }

    static let peep: [Group] = [
        g("Abas e workspaces", [
            ("⌘T", "Nova aba de terminal"),
            ("⌘W", "Fechar a aba selecionada"),
            ("⌘⇧N", "Novo workspace"),
        ]),
        g("Visualização", [
            ("⌘⇧C", "Alternar entre Grade e Canvas"),
            ("⌘↩", "Zoom e foco na aba (de novo para sair)"),
            ("⌘\\", "Mostrar ou ocultar a barra lateral"),
            ("⌘⇧O", "Abrir ou fechar o Peep Office"),
            ("⌘ + rolar", "No canvas, fora de um terminal: aproximar ou afastar"),
        ]),
        g("IA e voz", [
            ("⌘K", "Peep AI (chat)"),
            ("⌘⇧I", "Image Studio"),
            ("⌘⌥V", "Gravar voz e transcrever no terminal ativo"),
            ("⌘⇧X", "Explicar a saída do terminal ativo com IA"),
        ]),
        g("Produtividade", [
            ("⌘⇧E", "Editor de prompt para textos longos"),
            ("⌘↩ (no editor)", "Inserir o rascunho no terminal, sem Enter"),
            ("⌘/", "Esta lista de atalhos"),
            ("⌘R (em Skills)", "Atualizar a lista de skills, agents e MCPs"),
            ("⌘,", "Ajustes"),
        ]),
    ]

    static let claude: [Group] = [
        g("Na conversa", [
            ("Esc", "Interrompe o que o Claude está fazendo"),
            ("Esc Esc", "Volta a uma mensagem anterior da conversa"),
            ("Shift+Tab", "Troca o modo de permissão (normal, aceitar edições, plano)"),
            ("Ctrl+J", "Quebra de linha sem enviar"),
            ("\\ e depois Enter", "Quebra de linha sem enviar"),
            ("↑ / ↓", "Percorre os prompts anteriores"),
            ("Ctrl+C", "Limpa a entrada; duas vezes seguidas, sai"),
            ("Ctrl+D", "Encerra a sessão"),
            ("Ctrl+L", "Limpa a tela (a conversa continua)"),
        ]),
        g("Prefixos na caixa de entrada", [
            ("/", "Abre a lista de comandos (/help, /clear, /compact, /model…)"),
            ("!", "Modo bash: roda o comando no shell"),
            ("#", "Guarda uma instrução na memória (CLAUDE.md)"),
            ("@", "Menciona um arquivo ou pasta"),
        ]),
        g("Na linha de comando", [
            ("claude -c", "Continua a conversa mais recente da pasta"),
            ("claude -r", "Escolhe uma conversa anterior para retomar"),
            ("claude -p \"…\"", "Responde uma vez e sai (modo não interativo)"),
            ("claude --model …", "Escolhe o modelo da sessão"),
        ]),
    ]

    static let codex: [Group] = [
        g("Na conversa", [
            ("Esc", "Interrompe a tarefa em andamento"),
            ("Ctrl+C", "Cancela; repetido, sai do Codex"),
            ("Ctrl+D", "Sai do Codex com a entrada vazia"),
            ("/", "Abre a lista de comandos (/model, /init, /status, /diff…)"),
            ("@", "Procura um arquivo para citar no prompt"),
        ]),
        g("Na linha de comando", [
            ("codex resume --last", "Retoma a sessão mais recente"),
            ("codex exec \"…\"", "Roda uma tarefa sem a interface interativa"),
            ("codex -m …", "Escolhe o modelo"),
            ("codex -i arquivo", "Anexa uma imagem ao prompt inicial"),
            ("codex -s … / -a …", "Define o sandbox e a política de aprovação"),
            ("codex login", "Entra na conta"),
        ]),
    ]

    static let gemini: [Group] = [
        g("Na conversa", [
            ("Esc", "Cancela a resposta em andamento"),
            ("Ctrl+C", "Sai (pede confirmação na primeira vez)"),
            ("Ctrl+L", "Limpa a tela"),
        ]),
        g("Prefixos na caixa de entrada", [
            ("/", "Comandos (/help, /memory, /tools, /quit…)"),
            ("@", "Inclui o conteúdo de um arquivo ou pasta"),
            ("!", "Roda um comando no shell; sozinho, liga o modo shell"),
        ]),
    ]
}
