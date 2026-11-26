import SwiftUI
import AppKit

/// Biblioteca de snippets: busca, tags, variáveis {{nome}}, sugestões prontas e uso com um clique.
/// Nada roda sozinho: o comando vai para o terminal ativo e você aperta Enter (ou escolhe "Colar e executar").
struct SnippetLibraryView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @PState private var query = ""
    @PState private var tag: String? = nil
    @PState private var selectedID: UUID? = nil
    @PState private var draft = Snippet(title: "", body: "")
    @PState private var editing = false
    @PState private var values: [String: String] = [:]
    @PState private var collapsed: Set<String> = []
    @PState private var hoverID: UUID? = nil
    @PState private var tagInput = ""
    @PState private var showPicker = false
    @PState private var editorCtl = CodeEditorController()
    @FocusState private var searchFocused: Bool

    private struct ListSection: Identifiable {
        let id: String
        let title: String
        let icon: String
        let items: [Snippet]
    }

    private var all: [Snippet] { state.snippets }
    private var tags: [String] { Array(Set(all.flatMap { $0.tags ?? [] })).sorted() }
    private var filtered: [Snippet] {
        let q = query.lowercased()
        return all
            .filter { tag == nil || ($0.tags ?? []).contains(tag!) }
            .filter { q.isEmpty || "\($0.title) \($0.body) \(($0.tags ?? []).joined(separator: " ")) \($0.note ?? "")".lowercased().contains(q) }
    }
    private var selected: Snippet? { all.first { $0.id == selectedID } }
    private var target: String? {
        state.currentWorkspace.selectedTab.flatMap { state.tab($0) }.flatMap { $0.kind == .terminal ? $0.displayTitle : nil }
    }

    /// Mais usados primeiro; empate resolve por ordem alfabética.
    private func order(_ a: Snippet, _ b: Snippet) -> Bool {
        if (a.uses ?? 0) != (b.uses ?? 0) { return (a.uses ?? 0) > (b.uses ?? 0) }
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }

    /// Organização da lista: Fixados no topo, depois um grupo por tag (a primeira de cada snippet).
    private var sections: [ListSection] {
        let list = filtered.sorted(by: order)
        if list.isEmpty { return [] }
        if !query.isEmpty { return [ListSection(id: "q", title: "Resultados", icon: "magnifyingglass", items: list)] }
        if let t = tag { return [ListSection(id: "t:" + t, title: t.capitalized, icon: "number", items: list)] }
        var out: [ListSection] = []
        let pinned = list.filter { $0.pinned == true }
        if !pinned.isEmpty { out.append(ListSection(id: "pinned", title: "Fixados", icon: "pin.fill", items: pinned)) }
        let groups = Dictionary(grouping: list.filter { $0.pinned != true }) { ($0.tags ?? []).first ?? "" }
        let keys = groups.keys.sorted { a, b in a.isEmpty ? false : (b.isEmpty ? true : a < b) }
        for k in keys {
            out.append(ListSection(id: "t:" + k, title: k.isEmpty ? "Sem tag" : k.capitalized,
                                   icon: k.isEmpty ? "tray" : "number", items: groups[k] ?? []))
        }
        return out
    }

    /// Ordem visual dos itens (ignora grupos recolhidos): usada pelas setas do teclado.
    private var visibleIDs: [UUID] {
        sections.filter { !query.isEmpty || !collapsed.contains($0.id) }.flatMap { $0.items.map(\.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            // Coluna da lista acompanha a largura (responsivo): 36% entre 250 e 340 pt.
            GeometryReader { geo in
                HStack(spacing: 0) {
                    sidebar.frame(width: min(340, max(250, geo.size.width * 0.36)))
                    Rectangle().fill(Color.adlStroke).frame(width: 1)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Color.adlBG)
        .background(Button("") { searchFocused = true }.keyboardShortcut("f").opacity(0))
        .onKeyPress(.downArrow) { guard !editing else { return .ignored }; move(1); return .handled }
        .onKeyPress(.upArrow) { guard !editing else { return .ignored }; move(-1); return .handled }
        .onAppear { if selectedID == nil { selectedID = visibleIDs.first } }
    }

    // MARK: Cabeçalho
    private var header: some View {
        HStack(spacing: 10) {
            SectionLabel(number: "03", title: "Snippets")
            Text("\(all.count)").font(ADLFont.label(10)).foregroundColor(.adlDim)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color.adlPanel2))
            Text("Comandos que você repete, prontos para colar no terminal")
                .font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
            Spacer()
            Button { startNew() } label: { Label("Novo snippet", systemImage: "plus") }
                .buttonStyle(ADLButtonStyle()).keyboardShortcut("n")
            Button("Fechar") { dismiss() }.buttonStyle(ADLButtonStyle(prominent: false)).keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color.adlPanel)
    }

    // MARK: Lista
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchField
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        chip("Todos", on: tag == nil) { tag = nil }
                        ForEach(tags, id: \.self) { t in chip("#\(t)", on: tag == t) { tag = tag == t ? nil : t } }
                    }
                    .padding(.vertical, 1)
                }
            }

            if all.isEmpty {
                starterPack
            } else if filtered.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 20, weight: .light)).foregroundColor(.adlDim)
                    Text("Nada encontrado").font(ADLFont.heading(12)).foregroundColor(.adlText)
                    Text("Tente outra palavra ou limpe o filtro.").font(ADLFont.body(11)).foregroundColor(.adlDim)
                }
                .frame(maxWidth: .infinity).padding(.top, 30)
                Spacer()
            } else {
                list
            }
        }
        .padding(12)
        .background(Color.adlPanel.opacity(0.55))
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundColor(.adlDim).font(.system(size: 11, weight: .medium))
            TextField("Buscar nome, comando ou tag", text: $query)
                .textFieldStyle(.plain).font(ADLFont.body(12)).focused($searchFocused)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.escape) {
                    if query.isEmpty { return .ignored }
                    query = ""; return .handled
                }
            if query.isEmpty {
                Text("⌘F").font(ADLFont.label(9)).foregroundColor(.adlDim.opacity(0.7))
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.adlDim) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.adlBG)
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(searchFocused ? Color.adlTerracotta.opacity(0.6) : Color.adlStroke))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections) { sec in
                        sectionHeader(sec)
                        if !(query.isEmpty && collapsed.contains(sec.id)) {
                            ForEach(sec.items) { sn in row(sn).id(sn.id) }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .onChange(of: selectedID) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
            }
        }
    }

    private func sectionHeader(_ sec: ListSection) -> some View {
        let isCollapsed = query.isEmpty && collapsed.contains(sec.id)
        return Button {
            guard query.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                if isCollapsed { collapsed.remove(sec.id) } else { collapsed.insert(sec.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90)).frame(width: 8)
                Image(systemName: sec.icon).font(.system(size: 9, weight: .semibold))
                Text(sec.title.uppercased()).font(ADLFont.label(10)).tracking(1)
                Text("\(sec.items.count)").font(ADLFont.label(9)).opacity(0.7)
                Spacer(minLength: 0)
            }
            .foregroundColor(sec.id == "pinned" ? .adlGold : .adlDim)
            .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chip(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(ADLFont.label(10))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundColor(on ? .adlWarmWhite : .adlText)
                .background(Capsule().fill(on ? Color.adlTerracotta : Color.adlPanel2))
        }
        .buttonStyle(.plain)
    }

    private func row(_ sn: Snippet) -> some View {
        let on = sn.id == selectedID && !editing
        let hover = hoverID == sn.id
        let isPinned = sn.pinned == true
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 6) {
            Button { selectedID = sn.id; editing = false; values = [:] } label: {
                HStack(spacing: 10) {
                    SnippetGlyph(sn: sn, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sn.title).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                        Text(sn.body.components(separatedBy: "\n").first ?? "")
                            .font(.system(size: 10, design: .monospaced)).foregroundColor(.adlDim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hover || isPinned {
                Button { togglePin(sn) } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin").font(.system(size: 10, weight: .semibold))
                        .foregroundColor(isPinned ? .adlGold : .adlDim).frame(width: 18, height: 18)
                }
                .buttonStyle(.plain).help(isPinned ? "Desafixar" : "Fixar no topo")
            } else if let u = sn.uses, u > 0 {
                Text("\(u)×").font(ADLFont.label(9)).foregroundColor(.adlDim).frame(minWidth: 18)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(shape.fill(on ? Color.adlTerracotta.opacity(0.13) : (hover ? Color.adlPanel2.opacity(0.7) : Color.clear)))
        .overlay(shape.stroke(on ? Color.adlTerracotta.opacity(0.45) : Color.clear))
        .onHover { inside in
            if inside { hoverID = sn.id } else if hoverID == sn.id { hoverID = nil }
        }
        .contextMenu {
            Button("Colar no terminal") { use(sn, enter: false) }
            Button(isPinned ? "Desafixar" : "Fixar no topo") { togglePin(sn) }
            Divider()
            Button("Editar") { edit(sn) }
            Button("Duplicar") { duplicate(sn) }
            Divider()
            Button("Excluir", role: .destructive) { delete(sn) }
        }
    }

    /// Sugestões iniciais: biblioteca vazia não ajuda ninguém.
    private var starterPack: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Comece com estes").font(ADLFont.heading(13)).foregroundColor(.adlText)
            Text("Toque para adicionar. Depois edite à vontade.").font(ADLFont.body(11)).foregroundColor(.adlDim)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(SnippetLibraryView.starters, id: \.title) { s in
                        Button { add(s) } label: {
                            HStack(spacing: 10) {
                                SnippetGlyph(sn: s, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.title).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                                    Text(s.body).font(.system(size: 10, design: .monospaced)).foregroundColor(.adlDim).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "plus.circle.fill").foregroundColor(.adlGold)
                            }
                            .padding(8).background(Color.adlBG)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.adlStroke))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Button("Adicionar todos") { SnippetLibraryView.starters.forEach(add) }
                        .buttonStyle(ADLButtonStyle(prominent: false)).padding(.top, 4)
                }
            }
        }
    }

    // MARK: Detalhe
    @ViewBuilder private var detail: some View {
        if editing {
            editor
        } else if let sn = selected {
            viewer(sn)
        } else {
            emptyDetail
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 14) {
            SnippetGlyph(sn: Snippet(title: "", body: "", icon: "terminal.fill", color: "terracota"), size: 64)
            Text("Escolha um snippet ou crie um novo").font(ADLFont.heading(14)).foregroundColor(.adlText)
            Text("Use {{campo}} no comando para criar espaços que você preenche na hora.")
                .font(ADLFont.body(11)).foregroundColor(.adlDim).multilineTextAlignment(.center).frame(maxWidth: 340)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("$").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(CodeTheme.prompt)
                    Text(highlighted(Snippet.segments(of: "ssh {{usuario}}@{{host}} -p {{porta:22}}")))
                        .font(.system(size: 12, design: .monospaced))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .background(CodeTheme.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button { startNew() } label: { Label("Criar snippet", systemImage: "plus") }.buttonStyle(ADLButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Comando com as {{variáveis}} em destaque (sem valores preenchidos).
    private func highlighted(_ segs: [Snippet.Segment]) -> AttributedString {
        var out = AttributedString()
        for seg in segs {
            switch seg {
            case .text(let t):
                var a = AttributedString(t); a.foregroundColor = CodeTheme.text; out += a
            case .variable(let name, let fb):
                var a = AttributedString(fb.isEmpty ? "{{\(name)}}" : "{{\(name):\(fb)}}")
                a.foregroundColor = CodeTheme.variable; a.backgroundColor = CodeTheme.variable.opacity(0.16); out += a
            }
        }
        return out
    }

    private func viewer(_ sn: Snippet) -> some View {
        let vars = sn.variables
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(sn)
                if !vars.isEmpty { fillCard(vars) }
                terminalBlock(sn, hasVars: !vars.isEmpty)
                if looksSecret(sn.body) {
                    Label("Parece ter uma senha ou chave. Guarde segredos em Credenciais (Keychain), não em snippets.",
                          systemImage: "exclamationmark.shield")
                        .font(ADLFont.body(11)).foregroundColor(.adlTerracotta)
                }
                actions(sn, vars: vars)
            }
            .padding(20)
        }
    }

    private func hero(_ sn: Snippet) -> some View {
        let sw = SnippetStyle.swatch(for: sn)
        let isPinned = sn.pinned == true
        return HStack(alignment: .center, spacing: 14) {
            SnippetGlyph(sn: sn, size: 56)
            VStack(alignment: .leading, spacing: 6) {
                Text(sn.title).font(ADLFont.title(20)).foregroundColor(.adlText).lineLimit(2)
                if let note = sn.note, !note.isEmpty {
                    Text(note).font(ADLFont.body(12)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                }
                if let t = sn.tags, !t.isEmpty {
                    HStack(spacing: 5) { ForEach(t, id: \.self) { tagPill($0, sw.color) } }
                }
            }
            Spacer(minLength: 8)
            Button { togglePin(sn) } label: { Image(systemName: isPinned ? "pin.fill" : "pin") }
                .buttonStyle(SnippetIconButtonStyle(active: isPinned)).help(isPinned ? "Desafixar" : "Fixar no topo")
            Button { edit(sn) } label: { Label("Editar", systemImage: "pencil") }
                .buttonStyle(ADLButtonStyle(prominent: false))
        }
    }

    private func tagPill(_ t: String, _ color: Color) -> some View {
        Text("#\(t)").font(ADLFont.label(10)).foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    private func fillCard(_ vars: [(name: String, fallback: String)]) -> some View {
        card("PREENCHA OS CAMPOS", icon: "slider.horizontal.3") {
            VStack(spacing: 8) {
                ForEach(vars, id: \.name) { v in
                    HStack(spacing: 10) {
                        Text(v.name).font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.adlGold).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.adlGold.opacity(0.14)))
                            .frame(width: 120, alignment: .leading)
                        TextField(v.fallback.isEmpty ? "valor" : v.fallback, text: Binding(
                            get: { values[v.name] ?? "" }, set: { values[v.name] = $0 }))
                            .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                            .fieldBox()
                    }
                }
            }
        }
    }

    /// O comando como vai ser colado, num bloco que lembra um terminal.
    private func terminalBlock(_ sn: Snippet, hasVars: Bool) -> some View {
        let preview = sn.filled(values)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { c in
                    Circle().fill(Color(hex: UInt32(c)).opacity(0.85)).frame(width: 8, height: 8)
                }
                Spacer()
                Text(hasVars ? "VAI SER COLADO" : "COMANDO").font(ADLFont.label(9)).tracking(1).foregroundColor(CodeTheme.dim)
                Button { copy(preview) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundColor(CodeTheme.dim)
                }
                .buttonStyle(.plain).help("Copiar")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.04))
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("$").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(CodeTheme.prompt)
                Text(rendered(sn)).font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .background(CodeTheme.background)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.08)))
    }

    /// Prévia com os valores digitados em verde, padrões em dourado e campos vazios em vermelho.
    private func rendered(_ sn: Snippet) -> AttributedString {
        var out = AttributedString()
        for seg in sn.segments {
            switch seg {
            case .text(let t):
                var a = AttributedString(t); a.foregroundColor = CodeTheme.text; out += a
            case .variable(let name, let fb):
                let v = values[name] ?? ""
                var a: AttributedString
                if !v.isEmpty {
                    a = AttributedString(v)
                    a.foregroundColor = CodeTheme.prompt; a.backgroundColor = CodeTheme.prompt.opacity(0.14)
                } else if !fb.isEmpty {
                    a = AttributedString(fb)
                    a.foregroundColor = CodeTheme.variable; a.backgroundColor = CodeTheme.variable.opacity(0.16)
                } else {
                    a = AttributedString("‹\(name)›")
                    a.foregroundColor = Color(hex: 0xFF8F7A); a.backgroundColor = Color(hex: 0xFF8F7A).opacity(0.16)
                }
                out += a
            }
        }
        return out
    }

    private func actions(_ sn: Snippet, vars: [(name: String, fallback: String)]) -> some View {
        let canPaste = state.activeSession != nil
        let missing = vars.filter { $0.fallback.isEmpty && (values[$0.name] ?? "").isEmpty }.map(\.name)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { use(sn, enter: false) } label: { Label("Colar no terminal", systemImage: "text.insert") }
                    .buttonStyle(ADLButtonStyle()).keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canPaste).opacity(canPaste ? 1 : 0.45)
                Button { use(sn, enter: true) } label: { Label("Colar e executar", systemImage: "play.fill") }
                    .buttonStyle(ADLButtonStyle(prominent: false)).keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(!canPaste).opacity(canPaste ? 1 : 0.45)
                Button { copy(sn.filled(values)) } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    .buttonStyle(ADLButtonStyle(prominent: false))
                Spacer()
            }
            if !missing.isEmpty {
                Label("Faltam: " + missing.joined(separator: ", ") + ". Sem valor, o campo vai vazio.", systemImage: "exclamationmark.circle")
                    .font(ADLFont.body(11)).foregroundColor(.adlTerracotta)
            }
            HStack(spacing: 6) {
                Image(systemName: "terminal").font(.system(size: 10))
                Text(target.map { "Vai para \($0)  ·  ⌘↩ cola  ·  ⌘⇧↩ cola e executa" } ?? "Abra um terminal para colar. Por enquanto dá para copiar.")
            }
            .font(ADLFont.body(10)).foregroundColor(.adlDim)
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: 10))
                Text(usageText(sn))
            }
            .font(ADLFont.body(10)).foregroundColor(.adlDim)
        }
    }

    private func usageText(_ sn: Snippet) -> String {
        guard let u = sn.uses, u > 0 else { return "Ainda não usado" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "pt_BR"); f.unitsStyle = .full
        let when = sn.lastUsed.map { " · último uso " + f.localizedString(for: $0, relativeTo: Date()) } ?? ""
        return "Usado \(u) \(u == 1 ? "vez" : "vezes")" + when
    }

    // MARK: Editor
    private var editor: some View {
        let isNew = !all.contains { $0.id == draft.id }
        let valid = !draft.title.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(isNew ? "Novo snippet" : "Editar snippet").font(ADLFont.title(18)).foregroundColor(.adlText)
                    identityCard
                    commandCard
                    card("PARA QUE SERVE", icon: "text.bubble", trailing: "opcional") {
                        TextField("Quando usar este comando", text: Binding(get: { draft.note ?? "" }, set: { draft.note = $0 }))
                            .textFieldStyle(.plain).font(ADLFont.body(12)).fieldBox()
                    }
                    tagsCard
                    if looksSecret(draft.body) {
                        Label("Isto parece conter um segredo. Use Credenciais para guardar no Keychain.", systemImage: "exclamationmark.shield")
                            .font(ADLFont.body(11)).foregroundColor(.adlTerracotta)
                    }
                }
                .padding(20)
            }
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            HStack(spacing: 8) {
                Button { save() } label: { Label("Salvar", systemImage: "checkmark") }
                    .buttonStyle(ADLButtonStyle()).disabled(!valid).opacity(valid ? 1 : 0.45).keyboardShortcut("s")
                Button("Cancelar") { editing = false }.buttonStyle(ADLButtonStyle(prominent: false))
                Text("⌘S salva").font(ADLFont.body(10)).foregroundColor(.adlDim)
                Spacer()
                if !isNew {
                    Button(role: .destructive) { delete(draft) } label: { Label("Excluir", systemImage: "trash") }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Color.adlPanel)
        }
    }

    private var identityCard: some View {
        card("IDENTIDADE", icon: "paintpalette") {
            HStack(spacing: 14) {
                Button { showPicker.toggle() } label: {
                    ZStack(alignment: .bottomTrailing) {
                        SnippetGlyph(sn: draft, size: 60)
                        Image(systemName: "pencil.circle.fill").font(.system(size: 18))
                            .foregroundColor(.adlTerracotta)
                            .background(Circle().fill(Color.adlBG).frame(width: 15, height: 15))
                            .offset(x: 5, y: 5)
                    }
                }
                .buttonStyle(.plain).help("Escolher ícone, emoji e cor")
                .popover(isPresented: $showPicker, arrowEdge: .bottom) { GlyphPicker(draft: $draft) }

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Ex.: Subir o servidor de dev", text: $draft.title)
                        .textFieldStyle(.plain).font(ADLFont.heading(14)).fieldBox()
                    Text("Clique no ícone para trocar o símbolo, usar um emoji ou mudar a cor.")
                        .font(ADLFont.body(10)).foregroundColor(.adlDim)
                }
            }
        }
    }

    private var commandCard: some View {
        card("COMANDO", icon: "terminal") {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .topLeading) {
                    CodeEditor(text: $draft.body, controller: editorCtl).frame(minHeight: 120, maxHeight: 200)
                    if draft.body.isEmpty {
                        Text("git commit -m \"{{mensagem}}\"")
                            .font(.system(size: 13, design: .monospaced)).foregroundColor(CodeTheme.dim.opacity(0.7))
                            .padding(.leading, 11).padding(.top, 8).allowsHitTesting(false)
                    }
                }
                .background(CodeTheme.background)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.08)))

                HStack(spacing: 10) {
                    Button { editorCtl.insertVariable() } label: { Label("Inserir campo", systemImage: "curlybraces") }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                    Text("{{nome}} vira um campo; {{porta:3000}} tem valor padrão.")
                        .font(ADLFont.body(10)).foregroundColor(.adlDim).lineLimit(2)
                }
                let vars = draft.variables
                if !vars.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(vars, id: \.name) { v in
                            Text(v.fallback.isEmpty ? v.name : "\(v.name) = \(v.fallback)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundColor(.adlGold)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.adlGold.opacity(0.14)))
                        }
                    }
                }
            }
        }
    }

    private var tagsCard: some View {
        let current = draft.tags ?? []
        let pool = tags + ["git", "dev", "docker", "ssh", "abrir", "encerrar", "rede"]
        var seen = Set(current)
        let suggestions = pool.filter { seen.insert($0).inserted }.prefix(8)
        return card("TAGS", icon: "number", trailing: "Enter adiciona") {
            VStack(alignment: .leading, spacing: 10) {
                FlowLayout(spacing: 6) {
                    ForEach(current, id: \.self) { t in
                        HStack(spacing: 4) {
                            Text("#\(t)").font(ADLFont.label(11))
                            Button { draft.tags = current.filter { $0 != t } } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }.buttonStyle(.plain)
                        }
                        .foregroundColor(.adlWarmWhite)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color.adlTerracotta))
                    }
                    TextField(current.isEmpty ? "git, deploy, docker…" : "nova tag", text: $tagInput)
                        .textFieldStyle(.plain).font(ADLFont.body(12)).frame(width: 130)
                        .padding(.vertical, 4)
                        .onSubmit { commitTag() }
                        .onChange(of: tagInput) { _, v in if v.hasSuffix(",") { commitTag() } }
                }
                if !suggestions.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Sugestões").font(ADLFont.body(10)).foregroundColor(.adlDim)
                        FlowLayout(spacing: 5) {
                            ForEach(Array(suggestions), id: \.self) { t in
                                Button { draft.tags = current + [t] } label: {
                                    Text("+ \(t)").font(ADLFont.label(10)).foregroundColor(.adlText)
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Capsule().fill(Color.adlPanel2))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func commitTag() {
        let t = tagInput.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespaces).lowercased()
        tagInput = ""
        guard !t.isEmpty else { return }
        var cur = draft.tags ?? []
        if !cur.contains(t) { cur.append(t); draft.tags = cur }
    }

    private func card<C: View>(_ title: String, icon: String? = nil, trailing: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundColor(.adlGold) }
                Text(title).font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
                Spacer()
                if let trailing { Text(trailing).font(ADLFont.body(10)).foregroundColor(.adlDim.opacity(0.8)) }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.adlPanel)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.adlStroke))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Ações
    private func move(_ delta: Int) {
        let ids = visibleIDs
        guard !ids.isEmpty else { return }
        let i = ids.firstIndex(of: selectedID ?? UUID()) ?? (delta > 0 ? -1 : ids.count)
        selectedID = ids[max(0, min(ids.count - 1, i + delta))]
        editing = false; values = [:]
    }

    private func togglePin(_ sn: Snippet) {
        guard let i = state.snippets.firstIndex(where: { $0.id == sn.id }) else { return }
        state.snippets[i].pinned = (sn.pinned == true) ? nil : true
        state.scheduleSave()
    }

    private func use(_ sn: Snippet, enter: Bool) {
        guard let s = state.activeSession else { return }
        let text = TerminalSession.sanitize(sn.filled(values))
        if enter { s.submit(text) } else { s.sendRaw("\u{1B}[200~" + text + "\u{1B}[201~") }
        if let i = state.snippets.firstIndex(where: { $0.id == sn.id }) {
            state.snippets[i].uses = (state.snippets[i].uses ?? 0) + 1
            state.snippets[i].lastUsed = Date()
            state.scheduleSave()
        }
        s.focus()
        state.flash(enter ? "Executado: \(sn.title)" : "Colado: \(sn.title) — revise e aperte Enter")
        dismiss()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        state.flash("Copiado")
    }

    private func startNew() { draft = Snippet(title: "", body: ""); tagInput = ""; editing = true }
    private func edit(_ sn: Snippet) { draft = sn; tagInput = ""; editing = true }

    private func save() {
        commitTag()
        draft.title = draft.title.trimmingCharacters(in: .whitespaces)
        if draft.emoji?.isEmpty == true { draft.emoji = nil }
        if draft.note?.trimmingCharacters(in: .whitespaces).isEmpty == true { draft.note = nil }
        if draft.tags?.isEmpty == true { draft.tags = nil }
        if let i = state.snippets.firstIndex(where: { $0.id == draft.id }) { state.snippets[i] = draft }
        else { state.snippets.append(draft) }
        state.scheduleSave()
        selectedID = draft.id; editing = false; values = [:]
    }

    private func add(_ s: Snippet) {
        var copy = s; copy.id = UUID()
        guard !state.snippets.contains(where: { $0.title == s.title && $0.body == s.body }) else { return }
        state.snippets.append(copy); state.scheduleSave()
        if selectedID == nil { selectedID = copy.id }
    }

    private func duplicate(_ sn: Snippet) {
        var copy = sn; copy.id = UUID(); copy.title += " (cópia)"; copy.uses = nil; copy.lastUsed = nil; copy.pinned = nil
        state.snippets.append(copy); state.scheduleSave(); selectedID = copy.id
    }

    private func delete(_ sn: Snippet) {
        let alert = NSAlert()
        alert.messageText = "Excluir “\(sn.title)”?"
        alert.informativeText = "Não dá para desfazer."
        alert.addButton(withTitle: "Excluir"); alert.addButton(withTitle: "Cancelar")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        state.snippets.removeAll { $0.id == sn.id }; state.scheduleSave()
        editing = false; selectedID = visibleIDs.first
    }

    private func looksSecret(_ s: String) -> Bool {
        s.range(of: "(sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|password=\\S+|senha=\\S+|token=\\S{12,})",
                options: .regularExpression) != nil
    }

    /// Comandos do dia a dia do tmux do Peep Terminal e atalhos de abrir/encerrar.
    static let tmuxPack: [Snippet] = [
        Snippet(title: "tmux: ver as sessões do Peep", body: "tmux -L peep ls", emoji: "🧵", tags: ["tmux"], note: "Lista as sessões que mantêm suas abas vivas"),
        Snippet(title: "tmux: encerrar uma sessão", body: "tmux -L peep kill-session -t {{sessao}}", emoji: "🛑", tags: ["tmux"], note: "O nome aparece em 'tmux -L peep ls' (peep-xxxxxxxx)"),
        Snippet(title: "tmux: encerrar TODAS as sessões", body: "tmux -L peep kill-server", emoji: "💥", tags: ["tmux"], note: "Encerra tudo que roda nas abas; elas recomeçam do zero"),
        Snippet(title: "tmux: recarregar a configuração", body: "tmux -L peep source-file \"$HOME/Library/Application Support/PeepTerminal/tmux/peep-tmux.conf\"", emoji: "🔄", tags: ["tmux"]),
        Snippet(title: "tmux: rolar o histórico", body: "# Ctrl+B depois [  (sai com q)", emoji: "📜", tags: ["tmux"], note: "Só um lembrete: digite o atalho, não este texto"),
        Snippet(title: "Abrir a pasta no Finder", body: "open .", emoji: "📂", tags: ["abrir"]),
        Snippet(title: "Abrir o projeto no VS Code", body: "code .", emoji: "🧑‍💻", tags: ["abrir"]),
        Snippet(title: "Abrir um endereço no navegador", body: "open {{url:http://localhost:3000}}", emoji: "🌐", tags: ["abrir"]),
        Snippet(title: "Encerrar processos pelo nome", body: "pkill -f {{nome}}", emoji: "🧹", tags: ["encerrar"], note: "Para tudo que tenha esse texto no comando"),
        Snippet(title: "Encerrar quem usa a porta", body: "lsof -ti tcp:{{porta:3000}} | xargs kill", emoji: "⛔", tags: ["encerrar"]),
    ]

    static let starters: [Snippet] = [
        Snippet(title: "Status do git", body: "git status -sb", emoji: "🌿", tags: ["git"], note: "Ramo atual e o que mudou"),
        Snippet(title: "Commit rápido", body: "git add -A && git commit -m \"{{mensagem}}\"", emoji: "✅", tags: ["git"], note: "Adiciona tudo e faz o commit"),
        Snippet(title: "Desfazer último commit (mantém arquivos)", body: "git reset --soft HEAD~1", emoji: "↩️", tags: ["git"]),
        Snippet(title: "Quem está usando a porta", body: "lsof -nP -iTCP:{{porta:3000}} -sTCP:LISTEN", emoji: "🔌", tags: ["rede"], note: "Descobre o processo que ocupa a porta"),
        Snippet(title: "Servidor estático aqui", body: "python3 -m http.server {{porta:8000}} --bind 127.0.0.1", emoji: "🌐", tags: ["dev"]),
        Snippet(title: "Dev do projeto (npm)", body: "npm run dev", emoji: "🚀", tags: ["dev", "node"]),
        Snippet(title: "Containers rodando", body: "docker ps --format 'table {{.Names}}\\t{{.Status}}\\t{{.Ports}}'", emoji: "🐳", tags: ["docker"]),
        Snippet(title: "Maiores pastas aqui", body: "du -sh * .[^.]* 2>/dev/null | sort -h | tail -15", emoji: "📦", tags: ["sistema"]),
        Snippet(title: "Conectar por SSH", body: "ssh {{usuario}}@{{host}} -p {{porta:22}}", emoji: "🔐", tags: ["ssh"]),
        Snippet(title: "Abrir Claude com um pedido", body: "claude \"{{pedido}}\"", emoji: "🤖", tags: ["agentes"]),
    ]
}

// MARK: - Peças visuais do editor
private extension View {
    /// Caixa de campo de texto no padrão dos snippets.
    func fieldBox() -> some View {
        padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.adlBG)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Botão quadrado só com ícone (fixar etc.).
struct SnippetIconButtonStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(active ? .adlGold : .adlDim)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? Color.adlGold.opacity(0.15) : Color.adlPanel2))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Seletor de ícone, emoji e cor (abre ao clicar no ícone do snippet).
struct GlyphPicker: View {
    @Binding var draft: Snippet
    @PState private var mode = 0
    @PState private var custom = ""
    private let cols = Array(repeating: GridItem(.fixed(34), spacing: 6), count: 8)

    var body: some View {
        let accent = SnippetStyle.swatch(for: draft).color
        let hasEmoji = !(draft.emoji ?? "").isEmpty
        VStack(spacing: 12) {
            Picker("", selection: $mode) {
                Text("Ícones").tag(0)
                Text("Emojis").tag(1)
            }
            .pickerStyle(.segmented).labelsHidden()

            ScrollView {
                LazyVGrid(columns: cols, spacing: 6) {
                    if mode == 0 {
                        ForEach(SnippetStyle.icons, id: \.self) { name in
                            let on = !hasEmoji && draft.icon == name
                            Button { draft.icon = name; draft.emoji = nil } label: {
                                Image(systemName: name).font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(on ? .white : accent).frame(width: 34, height: 34)
                                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? accent : accent.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        ForEach(SnippetStyle.emojis, id: \.self) { e in
                            let on = draft.emoji == e
                            Button { draft.emoji = e } label: {
                                Text(e).font(.system(size: 18)).frame(width: 34, height: 34)
                                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? accent.opacity(0.28) : Color.adlPanel2.opacity(0.6)))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(on ? accent : .clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(2)
            }
            .frame(height: 176)

            if mode == 1 {
                HStack(spacing: 6) {
                    TextField("Colar outro emoji", text: $custom).textFieldStyle(.roundedBorder).font(ADLFont.body(12))
                        .onSubmit { useCustom() }
                    Button("Usar") { useCustom() }.buttonStyle(ADLButtonStyle(prominent: false)).disabled(custom.isEmpty)
                }
            }

            Rectangle().fill(Color.adlStroke).frame(height: 1)

            HStack(spacing: 9) {
                Button { draft.color = nil } label: {
                    ZStack {
                        Circle().stroke(Color.adlDim, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])).frame(width: 22, height: 22)
                        Image(systemName: "wand.and.stars").font(.system(size: 10)).foregroundColor(.adlDim)
                    }
                    .overlay(Circle().stroke(Color.adlText, lineWidth: 2).padding(-3).opacity(draft.color == nil ? 1 : 0))
                }
                .buttonStyle(.plain).help("Cor automática")
                ForEach(SnippetStyle.swatches) { sw in
                    Button { draft.color = sw.key } label: {
                        Circle().fill(sw.color).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.adlText, lineWidth: 2).padding(-3).opacity(draft.color == sw.key ? 1 : 0))
                    }
                    .buttonStyle(.plain).help(sw.name)
                }
            }

            Button { draft.icon = nil; draft.emoji = nil; draft.color = nil } label: {
                Label("Voltar ao automático", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.plain).font(ADLFont.body(11)).foregroundColor(.adlDim)
        }
        .padding(14)
        .frame(width: 342)
        .onAppear { mode = hasEmoji ? 1 : 0 }
    }

    private func useCustom() {
        guard let first = custom.trimmingCharacters(in: .whitespaces).first else { return }
        draft.emoji = String(first); custom = ""
    }
}
