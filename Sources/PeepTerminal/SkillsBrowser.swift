import SwiftUI

/// Um recurso que as CLIs de IA desta máquina já têm: skill, agent, comando ou servidor MCP.
struct AIResource: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case skill, agent, command, mcp
        var id: String { rawValue }
        var label: String {
            switch self { case .skill: "Skills"; case .agent: "Agents"; case .command: "Comandos"; case .mcp: "MCPs" }
        }
        var symbol: String {
            switch self { case .skill: "sparkles"; case .agent: "person.2"; case .command: "chevron.right.slash.chevron.left"; case .mcp: "server.rack" }
        }
        /// O que cada tipo é, em uma linha, para quem nunca ouviu falar.
        var purpose: String {
            switch self {
            case .skill: "Instruções que o agente carrega quando a tarefa pede. Chame pelo nome."
            case .agent: "Subagentes especializados que o agente principal pode acionar."
            case .command: "Atalhos de prompt: digite /nome no agente."
            case .mcp: "Servidores que dão ferramentas extras ao agente (APIs, bancos, apps)."
            }
        }
    }
    enum Source: String, CaseIterable { case claude = "Claude", codex = "Codex", gemini = "Gemini" }

    var id: String { "\(source.rawValue)/\(kind.rawValue)/\(name)" }
    var kind: Kind
    var source: Source
    var name: String
    var summary: String
    var path: String?

    /// Texto colado no terminal ativo (sem Enter: a pessoa revisa antes).
    var invocation: String {
        switch (kind, source) {
        case (.command, .codex): "/prompts:\(name) "
        case (.command, _): "/\(name) "
        case (.skill, .claude): "/\(name) "
        case (.skill, _): "Use a skill \(name) para "
        case (.agent, _): "Use o agente \(name) para "
        case (.mcp, _): "Use o MCP \(name) para "
        }
    }
}

/// Lê o que está instalado. Só leitura, fora da thread principal (são centenas de arquivos pequenos).
enum AIResourceScanner {
    static func scan() -> [AIResource] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func p(_ rel: String) -> String { (home as NSString).appendingPathComponent(rel) }
        var out: [AIResource] = []
        // Skills: pasta com SKILL.md
        for (dir, src) in [(".claude/skills", AIResource.Source.claude), (".codex/skills", .codex), (".gemini/skills", .gemini)] {
            for name in entries(p(dir)) {
                let file = p("\(dir)/\(name)/SKILL.md")
                guard FileManager.default.fileExists(atPath: file) else { continue }
                out.append(.init(kind: .skill, source: src, name: name, summary: describe(file), path: file))
            }
        }
        // Agents e comandos: arquivos .md (e .toml nos comandos do Gemini)
        for (dir, kind, src) in [(".claude/agents", AIResource.Kind.agent, AIResource.Source.claude),
                                 (".claude/commands", .command, .claude), (".codex/prompts", .command, .codex),
                                 (".gemini/commands", .command, .gemini)] {
            for f in entries(p(dir)) where f.hasSuffix(".md") || f.hasSuffix(".toml") {
                let file = p("\(dir)/\(f)")
                out.append(.init(kind: kind, source: src, name: (f as NSString).deletingPathExtension,
                                 summary: describe(file), path: file))
            }
        }
        // MCPs
        for name in jsonKeys(p(".claude.json"), "mcpServers") { out.append(.init(kind: .mcp, source: .claude, name: name, summary: "", path: nil)) }
        for name in jsonKeys(p(".gemini/settings.json"), "mcpServers") { out.append(.init(kind: .mcp, source: .gemini, name: name, summary: "", path: nil)) }
        if let toml = try? String(contentsOfFile: p(".codex/config.toml"), encoding: .utf8) {
            for line in toml.split(separator: "\n") where line.hasPrefix("[mcp_servers.") {
                let name = line.dropFirst("[mcp_servers.".count).prefix { $0 != "]" && $0 != "." }
                out.append(.init(kind: .mcp, source: .codex, name: String(name).trimmingCharacters(in: CharacterSet(charactersIn: "\"")), summary: "", path: nil))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func entries(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private static func jsonKeys(_ path: String, _ key: String) -> [String] {
        guard let d = FileManager.default.contents(atPath: path),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let m = o[key] as? [String: Any] else { return [] }
        return Array(m.keys)
    }

    /// `description:` do frontmatter, ou a primeira linha de texto do arquivo.
    static func describe(_ file: String) -> String {
        guard let h = FileHandle(forReadingAtPath: file), let data = try? h.read(upToCount: 8192) else { return "" }
        try? h.close()
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.components(separatedBy: "\n")
        if let line = lines.first(where: { $0.hasPrefix("description:") }) {
            var v = line.dropFirst("description:".count).trimmingCharacters(in: .whitespaces)
            if v == "|" || v == ">" || v.isEmpty, let i = lines.firstIndex(of: line), i + 1 < lines.count {
                v = lines[i + 1].trimmingCharacters(in: .whitespaces)
            }
            return v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        let body = text.hasPrefix("---") ? (text.components(separatedBy: "---").dropFirst(2).joined(separator: "---")) : text
        return body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("[") } ?? ""
    }
}

// MARK: Tela

struct SkillsView: View {
    @EnvironmentObject var state: AppState
    @PState private var items: [AIResource] = []
    @PState private var loading = true
    @PState private var kind: AIResource.Kind = .skill
    @PState private var source: AIResource.Source? = nil
    @PState private var query = ""
    @PState private var orchestrationInstalled = false

    private var filtered: [AIResource] {
        items.filter { $0.kind == kind && (source == nil || $0.source == source) }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query) }
    }

    private func count(_ k: AIResource.Kind) -> Int { items.filter { $0.kind == k && (source == nil || $0.source == source) }.count }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "03", title: "Skills, agents e MCPs")
            VStack(alignment: .leading, spacing: 12) {
                Text("O que as CLIs de IA desta máquina já sabem fazer. Clique num item para colar a chamada no terminal ativo; você revisa e aperta Enter.")
                    .font(ADLFont.body(12)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                orchestrationCard
                controls
                Text(kind.purpose).font(ADLFont.body(11)).foregroundColor(.adlDim)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            content
        }
        .background(Color.adlBG)
        .task { await reload() }
    }

    // Skill do Peep em destaque: é a que faz o time funcionar.
    private var orchestrationCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 16, weight: .semibold)).foregroundColor(.adlGold)
                .frame(width: 34, height: 34).background(Color.adlGold.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Orquestração do Peep").font(ADLFont.heading(13)).foregroundColor(.adlText)
                Text(orchestrationInstalled
                     ? "Instalada no Claude Code: os agentes sabem usar peep ask, check, portal…"
                     : "Ensina o Claude Code a coordenar os outros terminais com o comando peep.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(2)
            }
            Spacer()
            if orchestrationInstalled {
                Label("Instalada", systemImage: "checkmark.circle.fill").font(ADLFont.label(11)).foregroundColor(.adlGold)
            }
            Button(orchestrationInstalled ? "Atualizar" : "Instalar") {
                state.flash(Orchestrator.installForClaudeCode())
                Task { await reload() }
            }
            .buttonStyle(ADLButtonStyle(prominent: !orchestrationInstalled))
        }
        .padding(12)
        .background(Color.adlPanel)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(AIResource.Kind.allCases) { k in
                    Button { kind = k } label: {
                        HStack(spacing: 5) {
                            Image(systemName: k.symbol).font(.system(size: 11))
                            Text(k.label).font(ADLFont.label(12))
                            Text("\(count(k))").font(ADLFont.label(10))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(kind == k ? Color.adlWarmWhite.opacity(0.18) : Color.adlStroke))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(kind == k ? Color.adlTerracotta : Color.clear)
                        .foregroundColor(kind == k ? .adlWarmWhite : .adlText)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.adlPanel)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            Spacer(minLength: 8)

            Menu {
                Button("Todas as CLIs") { source = nil }
                Divider()
                ForEach(AIResource.Source.allCases, id: \.self) { s in Button(s.rawValue) { source = s } }
            } label: {
                Label(source?.rawValue ?? "Todas as CLIs", systemImage: "line.3.horizontal.decrease")
                    .font(ADLFont.label(12))
            }
            .menuStyle(.borderlessButton).fixedSize()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.adlDim).font(.system(size: 11))
                TextField("Buscar por nome ou descrição", text: $query).textFieldStyle(.plain).font(ADLFont.body(12))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.adlDim) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .frame(width: 230)
            .background(Color.adlPanel)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).foregroundColor(.adlDim).help("Atualizar a lista").keyboardShortcut("r")
        }
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: kind.symbol).font(.system(size: 26)).foregroundColor(.adlDim)
                Text(query.isEmpty ? "Nenhum item em \(kind.label.lowercased())." : "Nada encontrado para “\(query)”.")
                    .font(ADLFont.heading(13)).foregroundColor(.adlText)
                Text(query.isEmpty ? emptyHint : "Tente outro termo ou troque a CLI no filtro.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).multilineTextAlignment(.center)
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                    ForEach(filtered) { r in ResourceCard(resource: r) { use(r) } }
                }
                .padding(18)
            }
        }
    }

    private var emptyHint: String {
        switch kind {
        case .skill: "Skills ficam em ~/.claude/skills (Claude), ~/.codex/skills e ~/.gemini/skills."
        case .agent: "Agents ficam em ~/.claude/agents, um arquivo .md por agente."
        case .command: "Comandos ficam em ~/.claude/commands, ~/.codex/prompts e ~/.gemini/commands."
        case .mcp: "Servidores MCP vêm de ~/.claude.json, ~/.codex/config.toml e ~/.gemini/settings.json."
        }
    }

    private func reload() async {
        loading = items.isEmpty
        let found = await Task.detached(priority: .userInitiated) { AIResourceScanner.scan() }.value
        items = found
        orchestrationInstalled = found.contains { $0.kind == .skill && $0.source == .claude && $0.name == "peep-orchestration" }
        loading = false
    }

    /// Cola no terminal ativo, sem Enter. Sem terminal, copia.
    private func use(_ r: AIResource) {
        if let s = state.activeSession, s.running {
            s.sendRaw(TerminalSession.sanitize(r.invocation))
            state.flash("Colado no terminal: \(r.invocation.trimmingCharacters(in: .whitespaces)) — complete e aperte Enter")
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(r.invocation, forType: .string)
            state.flash("Nenhum terminal ativo: copiei “\(r.invocation.trimmingCharacters(in: .whitespaces))”")
        }
    }
}

private struct ResourceCard: View {
    let resource: AIResource
    let action: () -> Void
    @PState private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(resource.name).font(ADLFont.heading(13)).foregroundColor(.adlText).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(resource.source.rawValue).font(ADLFont.label(9)).tracking(0.6)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundColor(.adlGold)
                        .overlay(Capsule().stroke(Color.adlGold.opacity(0.45)))
                }
                Text(resource.summary.isEmpty ? "Sem descrição." : resource.summary)
                    .font(ADLFont.body(11)).foregroundColor(.adlDim)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "text.cursor").font(.system(size: 9))
                    Text(resource.invocation.trimmingCharacters(in: .whitespaces))
                        .font(.system(size: 10, design: .monospaced)).lineLimit(1)
                }
                .foregroundColor(hovering ? .adlTerracotta : .adlDim.opacity(0.8))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(hovering ? Color.adlPanel2 : Color.adlPanel)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(hovering ? Color.adlTerracotta.opacity(0.6) : Color.adlStroke))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(resource.summary.isEmpty ? resource.name : resource.summary)
        .contextMenu {
            Button("Copiar chamada") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(resource.invocation, forType: .string)
            }
            if let path = resource.path {
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                Button("Abrir arquivo") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
        }
    }
}
