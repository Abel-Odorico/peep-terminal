import SwiftUI
import UniformTypeIdentifiers

enum SheetKind: String, Identifiable {
    case snippets, credentials, skills, remote, bookmarks, themes
    var id: String { rawValue }
}

enum RenameTarget: Identifiable, Equatable {
    case workspace(UUID), tab(UUID)
    var id: String {
        switch self { case .workspace(let i): return "w\(i)"; case .tab(let i): return "t\(i)" }
    }
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @PState private var sheet: SheetKind?
    @PState private var renameText = ""
    @ObservedObject private var theme = ThemeCenter.shared
    @ObservedObject private var sidebarPrefs = SidebarPrefs.shared

    var body: some View {
        HStack(spacing: 0) {
            if state.showSidebar {
                SidebarView(sheet: $sheet).frame(width: sidebarPrefs.width)
                SidebarResizeHandle()
            }
            VStack(spacing: 0) {
                TabBarView()
                Rectangle().fill(Color.adlStroke).frame(height: 1)
                WorkspaceContentView()
            }
        }
        // Troca de tema: recria a árvore para as cores dinâmicas se resolverem de novo (os terminais são mantidos).
        .id(theme.themeID)
        .background(Color.adlBG)
        .overlay(alignment: .bottom) {
            if let msg = state.statusMessage {
                ToastView(message: msg)
                    .padding(.bottom, 18)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: state.statusMessage)
        .peepUpdateSheets()
        .onAppear { UpdateCenter.shared.launchCheck() }
        .animation(.easeOut(duration: 0.25), value: state.showSidebar)
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .snippets: SnippetLibraryView()
                case .credentials: CredentialsView()
                case .skills: SkillsView()
                case .remote: RemoteView()
                case .bookmarks: BookmarksView()
                case .themes: ThemePickerView()
                }
            }
            .environmentObject(state).environmentObject(settings)
            .background(Color.adlBG)   // corpo das telas no tema (antes ficava o cinza do sistema)
            .id(theme.themeID)   // o sheet também se redesenha quando o tema muda
            .peepSheet([.skills, .snippets, .credentials, .themes].contains(kind) ? 900 : 680,
                       [.skills, .snippets, .credentials, .themes].contains(kind) ? 640 : 520)
        }
        .sheet(isPresented: $state.showTmuxCenter) {
            TmuxCenterView().environmentObject(state).environmentObject(settings)
                .background(Color.adlBG)
                .peepSheet(720, 640)
        }
        .sheet(isPresented: $state.showNewTerminal) {
            NewTerminalSheet().environmentObject(state).environmentObject(settings)
                .background(Color.adlBG)
                .peepSheet(600, 600)
        }
        .sheet(isPresented: $state.showAIChat) {
            AIChatView().environmentObject(state).environmentObject(settings)
                .peepSheet(760, 600)
        }
        .sheet(isPresented: $state.showImageStudio) {
            ImageStudioView().environmentObject(state).environmentObject(settings)
                .peepSheet(900, 620)
        }
        .sheet(item: $state.planDraft) { draft in
            PlanPreview(draft: draft, autoModel: settings.autoModel).environmentObject(state).environmentObject(settings)
                .peepSheet(760, 580)
        }
        .alert("Renomear", isPresented: Binding(get: { state.renaming != nil }, set: { if !$0 { state.renaming = nil } })) {
            TextField("Nome", text: $renameText)
            Button("Cancelar", role: .cancel) { state.renaming = nil }
            Button("Salvar") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, let target = state.renaming {
                    switch target {
                    case .workspace(let id): state.renameWorkspace(id, to: name)
                    case .tab(let id): state.updateTab(id) { $0.title = name }
                    }
                }
                state.renaming = nil
            }
        }
        .onChange(of: state.renaming) { _, target in
            guard let target else { return }
            switch target {
            case .workspace(let id): renameText = state.workspaces.first { $0.id == id }?.name ?? ""
            case .tab(let id): renameText = state.tab(id)?.title ?? ""
            }
        }
        .onChange(of: settings.themeID) { _, _ in state.applyAppearanceToAll() }
        .onChange(of: settings.fontName) { _, _ in state.applyAppearanceToAll() }
        .onChange(of: settings.fontSize) { _, _ in state.applyAppearanceToAll() }
    }
}

// MARK: Barra lateral
struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @Binding var sheet: SheetKind?
    @ObservedObject private var prefs = SidebarPrefs.shared

    private var terminalTabs: [TabModel] { state.workspaces.flatMap(\.tabs).filter { $0.kind == .terminal } }
    private var agentCount: Int { terminalTabs.filter { $0.cli != .terminal || $0.role?.isEmpty == false }.count }
    private var runningCount: Int { terminalTabs.filter { state.sessions[$0.id]?.running == true }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                MonogramView(size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text("Peep Terminal").font(ADLFont.title(15)).foregroundColor(.adlText)
                        VersionBadge()
                    }
                    Text("Sofisticação. Precisão.").font(ADLFont.body(10)).foregroundColor(.adlDim)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)

            // Números rápidos + ações da barra
            HStack(spacing: 6) {
                SidebarStat(value: "\(runningCount)/\(terminalTabs.count)", label: "rodando",
                            tint: runningCount > 0 ? .adlGold : .adlText)
                SidebarStat(value: "\(state.workspaces.count)", label: "workspaces")
                SidebarStat(value: Tmux.isInstalled ? (state.settings.tmuxEnabled ? "on" : "off") : "—", label: "tmux",
                            tint: Tmux.isInstalled && state.settings.tmuxEnabled ? .adlGold : .adlDim)
            }
            .padding(.horizontal, 14)

            UpdateBanner()

            HStack(spacing: 6) {
                Button { state.newTab() } label: {
                    Label("Novo terminal", systemImage: "plus").font(ADLFont.heading(11.5))
                }
                .buttonStyle(ADLButtonStyle())
                Spacer(minLength: 0)
                SidebarIconButton(icon: "plus.square.on.square", help: "Expandir todas as seções") {
                    withAnimation(.easeOut(duration: 0.2)) { prefs.expandAll() }
                }
                SidebarIconButton(icon: "minus.square", help: "Recolher todas as seções") {
                    withAnimation(.easeOut(duration: 0.2)) { prefs.collapseAll() }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Rectangle().fill(Color.adlStroke).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    CollapsibleSection(id: "workspaces", number: "01", title: "Workspaces", count: state.workspaces.count) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(state.workspaces) { ws in
                                WorkspaceRow(ws: ws, selected: ws.id == state.selectedWorkspaceID)
                            }
                            Button { state.newWorkspace() } label: {
                                Label("Novo workspace", systemImage: "plus").font(ADLFont.label(11))
                            }
                            .buttonStyle(.plain).foregroundColor(.adlGold).padding(.leading, 10).padding(.top, 2)
                        }
                    }

                    CollapsibleSection(id: "files", number: "02", title: "Pasta do projeto") {
                        ProjectFilesSection()
                    }

                    CollapsibleSection(id: "favorites", number: "03", title: "Favoritos", count: state.bookmarks.count) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(state.bookmarks.prefix(10)) { b in
                                Button { open(b) } label: {
                                    Label(b.title, systemImage: b.isFolder ? "folder" : (b.script.isEmpty ? "star" : "bolt"))
                                        .font(ADLFont.body(12)).lineLimit(1)
                                }.buttonStyle(.plain).foregroundColor(.adlText).help(b.target)
                            }
                            if state.bookmarks.isEmpty {
                                Text("Pastas e sites que você abre sempre: um clique abre o terminal na pasta ou o site no navegador.")
                                    .font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                            }
                            Button(state.bookmarks.isEmpty ? "Adicionar favorito…" : "Gerenciar…") { sheet = .bookmarks }
                                .buttonStyle(.plain).font(ADLFont.label(11)).foregroundColor(.adlGold)
                        }
                    }

                    CollapsibleSection(id: "agentRoster", number: "04", title: "Agentes", count: agentCount) {
                        AgentsSection()
                    }

                    CollapsibleSection(id: "agents", number: "05", title: "Ferramentas de IA") {
                        VStack(alignment: .leading, spacing: 2) {
                            toolButton("Skills, agents e MCPs", "O que suas CLIs de IA já sabem fazer", "sparkles") { sheet = .skills }
                            toolButton("Snippets", "\(state.snippets.count) comandos prontos", "text.append") { sheet = .snippets }
                            toolButton("Sessões (tmux)", "Terminais que não caem", "arrow.triangle.2.circlepath") { state.showTmuxCenter = true }
                        }
                    }

                    CollapsibleSection(id: "ai", number: "06", title: "IA do app") {
                        VStack(alignment: .leading, spacing: 2) {
                            toolButton("Peep AI", "Chat com a sua chave de IA", "bubble.left.and.text.bubble.right") { state.showAIChat = true }
                            toolButton("Image Studio", "Gerar e editar imagens", "photo.on.rectangle") { state.showImageStudio = true }
                        }
                    }

                    CollapsibleSection(id: "connections", number: "07", title: "Conexões") {
                        VStack(alignment: .leading, spacing: 2) {
                            toolButton("Credenciais", "SSH, bancos e chaves no Keychain", "key") { sheet = .credentials }
                            toolButton("Acesso remoto", state.settings.remoteEnabled ? "Ligado · celular" : "Desligado · celular",
                                       "iphone.gen3", badge: state.settings.remoteEnabled ? .adlGold : nil) { sheet = .remote }
                        }
                    }

                    CollapsibleSection(id: "appearance", number: "08", title: "Aparência") {
                        toolButton("Temas", "\(AppTheme.theme(id: ThemeCenter.shared.themeID).name) · 5 visuais",
                                   "paintpalette") { sheet = .themes }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 12)
            }
        }
        .background(Color.adlPanel)
        .onReceive(NotificationCenter.default.publisher(for: .peepOpenSheet)) { n in
            if let raw = n.object as? String, let k = SheetKind(rawValue: raw) { sheet = k }
        }
    }

    /// Ferramenta com uma linha dizendo para que serve: o nome sozinho não explica o propósito.
    private func toolButton(_ title: String, _ subtitle: String, _ icon: String, badge: Color? = nil,
                            _ action: @escaping () -> Void) -> some View {
        ToolRow(title: title, subtitle: subtitle, icon: icon, badge: badge, action: action)
    }

    private func open(_ b: Bookmark) {
        if b.isFolder {
            state.newTab(cli: .terminal, title: URL(fileURLWithPath: b.target).lastPathComponent, cwd: b.target)
        } else {
            state.openWeb(b.target, script: b.script)
        }
    }
}

struct WorkspaceRow: View {
    @EnvironmentObject var state: AppState
    let ws: Workspace
    let selected: Bool
    var body: some View {
        Button { state.selectedWorkspaceID = ws.id; state.zoomedTabID = nil } label: {
            HStack {
                Image(systemName: ws.mode == .canvas ? "square.grid.3x3.topleft.filled" : "rectangle.split.2x2")
                    .foregroundColor(selected ? .adlGold : .adlDim)
                Text(ws.name).font(ADLFont.heading(13)).lineLimit(1)
                Spacer()
                Text("\(ws.tabs.count)").font(ADLFont.label(10)).foregroundColor(.adlDim)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(selected ? Color.adlPanel2 : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundColor(.adlText)
        .contextMenu {
            Button("Renomear…") { state.renaming = .workspace(ws.id) }
            Button("Fechar workspace", role: .destructive) { state.closeWorkspace(ws.id) }
                .disabled(state.workspaces.count < 2)
        }
    }
}

// MARK: Barra de abas
struct TabBarView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var alerts = AlertCenter.shared
    @EnvironmentObject var settings: AppSettings
    @PState private var confirmCloseOthers = false
    private var currentCwd: String? {
        state.currentWorkspace.selectedTab.flatMap { state.tab($0) }.flatMap { $0.kind == .terminal ? $0.cwd : nil }
    }
    private let emojis = ["", "🚀", "🧪", "🧠", "🛠️", "📦", "🔥", "🎼", "🌐", "📝"]
    private let colors: [(String, UInt32)] = [("Dourado", ADL.gold), ("Terracota", ADL.terracotta), ("Petróleo", ADL.teal),
                                              ("Oliva", ADL.olive), ("Bordô", ADL.burgundy), ("Areia", ADL.sand)]

    var body: some View {
        let ws = state.currentWorkspace
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(ws.tabs) { tab in chip(tab, selected: ws.selectedTab == tab.id) }
                }.padding(.horizontal, 8)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                // Clique no + abre um terminal na pasta da aba atual; a seta abre o menu completo.
                HStack(spacing: 0) {
                    Button { state.newTab(cwd: currentCwd) } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain).help("Novo terminal (⌘T)")
                    PopoverMenu(icon: "chevron.down", help: "Mais opções de terminal (⌘⇧T)") { close in
                        PopRow(title: "Novo terminal com opções…", symbol: "slider.horizontal.3", close: close) { state.showNewTerminal = true }
                        PopDivider()
                        PopRow(title: "Claude com tmux  ⌘⌥1", symbol: "sparkles", close: close) { state.quickLaunch(.claude) }
                        PopRow(title: "Codex com tmux  ⌘⌥2", symbol: "chevron.left.forwardslash.chevron.right", close: close) { state.quickLaunch(.codex) }
                        PopDivider()
                        ForEach(LaunchCLI.allCases) { cli in
                            PopRow(title: cli.label, symbol: cli.symbol, close: close) { state.newTab(cli: cli, cwd: currentCwd) }
                        }
                        PopRow(title: "Navegador", symbol: "globe", close: close) { state.openWeb("https://duckduckgo.com") }
                        if !settings.recentFolders.isEmpty {
                            PopDivider()
                            Text("PASTAS RECENTES").font(ADLFont.label(9)).foregroundColor(.adlDim).padding(.horizontal, 8)
                            ForEach(settings.recentFolders, id: \.self) { path in
                                PopRow(title: (path as NSString).lastPathComponent, symbol: "folder", close: close) { state.newTab(cwd: path) }
                            }
                        }
                    }
                }

                // Limpar: clique no pincel limpa todos; a seta abre as outras opções.
                HStack(spacing: 0) {
                    Button { state.clearAllTerminals() } label: { Image(systemName: "paintbrush") }
                        .buttonStyle(.plain).help("Limpar todos os terminais")
                    PopoverMenu(icon: "chevron.down", help: "Opções de limpeza (⌘⌥K limpa o atual)") { close in
                        PopRow(title: "Limpar este terminal", symbol: "eraser", close: close) { state.clearActiveTerminal() }
                        PopRow(title: "Limpar todos os terminais", symbol: "eraser.fill", close: close) { state.clearAllTerminals() }
                        PopDivider()
                        PopRow(title: "Fechar terminais encerrados", symbol: "xmark.circle", close: close) { state.closeEndedTerminals() }
                        PopRow(title: "Fechar todos, menos este…", symbol: "xmark.square", destructive: true, close: close) { confirmCloseOthers = true }
                        if Tmux.isInstalled {
                            PopDivider()
                            PopRow(title: "Remover sessões tmux órfãs", symbol: "trash", close: close) { state.cleanOrphanTmuxSessions() }
                        }
                    }
                }

                Rectangle().fill(Color.adlStroke).frame(width: 1, height: 18)
                ToolbarTools()
                if let cwd = currentCwd {
                    ProjectCostButton(cwd: cwd)
                }
                Rectangle().fill(Color.adlStroke).frame(width: 1, height: 18)

                if ws.mode == .grid {
                    GridLayoutButton()   // presets, linhas × colunas, mesclas e templates
                }

                Picker("", selection: Binding(get: { ws.mode }, set: { state.setMode($0) })) {
                    Image(systemName: "rectangle.split.2x2").tag(WorkspaceMode.grid)
                    Image(systemName: "square.grid.3x3.topleft.filled").tag(WorkspaceMode.canvas)
                }
                .pickerStyle(.segmented).frame(width: 84).labelsHidden()

                Button {
                    state.zoomedTabID = state.zoomedTabID == nil ? ws.selectedTab : nil
                } label: {
                    Image(systemName: state.zoomedTabID == nil ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.plain).help("Zoom e foco (⌘↩)")

                Button { state.showOffice.toggle() } label: {
                    Image(systemName: state.showOffice ? "building.2.fill" : "building.2")
                        .foregroundColor(state.showOffice ? .adlGold : .adlText)
                }
                .buttonStyle(.plain).help("Peep Office: o que cada agente está fazendo (⌘⇧O)")

                MicButton(voice: state.voice)
                VoiceOrchestrateButton(voice: state.voice)

                Button { state.showSidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain)
            }
            .padding(.trailing, 14)
        }
        .frame(height: 40)
        .background(Color.adlPanel)
        .foregroundColor(.adlText)
        .confirmationDialog("Fechar todos os terminais, menos o selecionado?", isPresented: $confirmCloseOthers, titleVisibility: .visible) {
            Button("Fechar (encerra as sessões tmux deles)", role: .destructive) { state.closeOtherTerminals() }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Terminais fixados são mantidos.") }
    }

    @ViewBuilder
    private func chip(_ tab: TabModel, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color(hex: tab.colorHex)).frame(width: 7, height: 7)
            AlertBadge(reason: alerts.attention[tab.id])
            if tab.autoApprove == true {
                Image(systemName: "bolt.shield.fill").font(.system(size: 9)).foregroundColor(.adlGold)
                    .help("Modo Automático: aprova sozinho o que não é perigoso")
            }
            if tab.kind == .web { Image(systemName: "globe").font(.system(size: 10)) }
            Text(tab.displayTitle).font(ADLFont.heading(12)).lineLimit(1)
            if tab.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundColor(.adlGold) }
            Button { state.closeTab(tab.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundColor(.adlDim)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(selected ? Color.adlPanel2 : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(selected ? Color.adlGold : Color.clear).frame(height: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { state.mutateCurrent { $0.selectedTab = tab.id } }
        // Arrastar a aba sobre outra (ou sobre um painel da grade) troca as posições.
        .draggable(GridOps.payload(tab.id)) {
            Text(tab.displayTitle).font(ADLFont.heading(12)).padding(6).background(Color.adlPanel2)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(GridOps.tabID(from:)) else { return false }
            return GridOps.swap(state, id, tab.id)
        }
        .contextMenu {
            Button("Renomear…") { state.renaming = .tab(tab.id) }
            Menu("Emoji") {
                ForEach(emojis, id: \.self) { e in
                    Button(e.isEmpty ? "Nenhum" : e) { state.updateTab(tab.id) { $0.emoji = e } }
                }
            }
            Menu("Cor") {
                ForEach(colors, id: \.0) { c in Button(c.0) { state.updateTab(tab.id) { $0.colorHex = c.1 } } }
            }
            if tab.kind == .terminal {
                Menu("Modo de execução") {
                    Button((tab.autoApprove != true ? "✓ " : "") + "Pedir aprovação (padrão)") {
                        state.updateTab(tab.id) { $0.autoApprove = nil }
                    }
                    Button((tab.autoApprove == true ? "✓ " : "") + "Automático (pergunta só no perigoso)") {
                        state.updateTab(tab.id) { $0.autoApprove = true }
                    }
                }
            }
            Button(tab.pinned ? "Desafixar" : "Fixar") { state.togglePin(tab.id) }
            Button("Duplicar") { state.duplicateTab(tab.id) }
            if tab.kind == .terminal {
                Divider()
                Button((tab.persistent ?? settings.tmuxEnabled) ? "Desligar sessão persistente (tmux)…" : "Ligar sessão persistente (tmux)…") {
                    state.togglePersistent(tab.id)
                }
                Button("Sessões do tmux…") { state.showTmuxCenter = true }
            }
            Divider()
            Button("Fechar", role: .destructive) { state.closeTab(tab.id) }
        }
    }
}

// MARK: Conteúdo do workspace
struct WorkspaceContentView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        let ws = state.currentWorkspace
        if state.showOffice {
            OfficeView()
        } else if let z = state.zoomedTabID, let tab = state.tab(z) {
            PaneView(tab: tab, selected: true).padding(6)
        } else if ws.mode == .grid {
            GridView(ws: ws)
        } else {
            CanvasView(wsID: ws.id)
        }
    }
}

struct GridView: View {
    let ws: Workspace
    // Grade N×M com mesclas e costuras: ver Grid/GridCanvas.swift.
    var body: some View { GridCanvas(ws: ws) }
}

/// Um painel: cabeçalho (título, id do peep, ações) + terminal ou página web.
struct PaneView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    let tab: TabModel
    let selected: Bool
    @PState private var dropping = false
    @ObservedObject private var alerts = AlertCenter.shared

    private func paneButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.buttonStyle(.plain).help(help)
    }

    private func copySelection() {
        if state.session(for: tab).copySelection() { state.flash("Seleção copiada") }
        else { state.flash("Nada selecionado. Segure Shift e arraste para selecionar.") }
    }

    private func copyScreen() {
        state.flash(state.session(for: tab).copyScreen() ? "Tela copiada" : "Nada para copiar")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: tab.colorHex)).frame(width: 7, height: 7)
                AlertBadge(reason: alerts.attention[tab.id])
                Text(tab.displayTitle).font(ADLFont.heading(12)).lineLimit(1)
                if tab.kind == .terminal {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("peep ask \(tab.shortID) \"\"", forType: .string)
                        state.flash("Copiado: peep ask \(tab.shortID)")
                    } label: {
                        Text(tab.shortID).font(ADLFont.label(10)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.adlPanel2).clipShape(Capsule())
                    }.buttonStyle(.plain).help("Id para o comando peep (clique para copiar)")
                }
                Spacer()
                if tab.kind == .terminal {
                    PaneMicButton(voice: state.voice, tabID: tab.id)
                    ProjectCostButton(cwd: tab.cwd, compact: true)
                    paneButton("doc.on.doc", "Copiar a seleção (⌘C). Shift + arrastar seleciona mesmo dentro de Claude/tmux.") { copySelection() }
                    paneButton("text.alignleft", "Copiar tudo que está na tela") { copyScreen() }
                    paneButton("photo", "Anexar imagem ou arquivo (também dá para arrastar ou colar com ⌘V)") {
                        ImageSender.pickAndInsert(into: state.session(for: tab))
                    }
                }
                Button { state.zoomedTabID = state.zoomedTabID == tab.id ? nil : tab.id } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }.buttonStyle(.plain)
                Button { state.closeTab(tab.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.adlPanel)
            .foregroundColor(.adlText)
            .contentShape(Rectangle())
            .onTapGesture { state.mutateCurrent { $0.selectedTab = tab.id } }

            Group {
                if tab.kind == .terminal {
                    let session = state.session(for: tab)
                    TerminalHost(session: session)
                        .background(Color(nsColor: NSColor(hex: settings.theme.background)))
                        .onDrop(of: [UTType.fileURL, UTType.image], isTargeted: $dropping) { providers in
                            ImageSender.handleDrop(providers, into: session)
                        }
                        .overlay {
                            if dropping {
                                RoundedRectangle(cornerRadius: 6).stroke(Color.adlGold, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                    .padding(4).allowsHitTesting(false)
                            }
                        }
                } else {
                    WebTabView(tab: tab)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(selected ? Color.adlGold : Color.adlStroke, lineWidth: selected ? 1.5 : 1))
    }
}

struct MicButton: View {
    @ObservedObject var voice: VoiceRecorder
    var body: some View {
        let on = voice.isRecording(for: .activeTerminal)
        Button { voice.toggle(target: .activeTerminal) } label: {
            Image(systemName: on ? "mic.fill" : "mic")
                .foregroundColor(on ? .adlTerracotta : .adlText)
        }
        .buttonStyle(.plain).help("Ditar para o terminal ativo (⌥⌘V). Motor em Ajustes → Ditado")
    }
}

struct VoiceOrchestrateButton: View {
    @ObservedObject var voice: VoiceRecorder
    var body: some View {
        let on = voice.isRecording(for: .orchestrationNote)
        Button { voice.toggle(target: .orchestrationNote) } label: {
            Image(systemName: on ? "waveform.circle.fill" : "waveform.badge.mic")
                .foregroundColor(on ? .adlTerracotta : .adlText)
        }
        .buttonStyle(.plain).help("Orquestrar por voz: dite o briefing direto numa nota do Canvas")
    }
}

struct PaneMicButton: View {
    @ObservedObject var voice: VoiceRecorder
    let tabID: UUID
    var body: some View {
        let on = voice.isRecording(for: .terminal(tabID))
        Button { voice.toggle(target: .terminal(tabID)) } label: {
            Image(systemName: on ? "mic.fill" : "mic")
                .foregroundColor(on ? .adlTerracotta : .adlText)
        }
        .buttonStyle(.plain).help("Ditar para este terminal (mesmo se você trocar de aba durante a fala)")
    }
}

struct ToastView: View {
    let message: String
    var body: some View {
        let shape = Capsule()
        return Text(message)
            .font(ADLFont.body(12))
            .foregroundColor(.adlWarmWhite)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(shape.fill(Color.adlBlue))
            .overlay(shape.stroke(Color.adlGold.opacity(0.5), lineWidth: 1))
    }
}

/// Linha de ferramenta do menu lateral: ícone em bloco, nome e propósito.
struct ToolRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var badge: Color? = nil
    let action: () -> Void
    @PState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(hovering ? .adlGold : .adlText)
                    .frame(width: 28, height: 28)
                    .background(Color.adlPanel2)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let badge { Circle().fill(badge).frame(width: 7, height: 7).offset(x: 2, y: -2) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                    Text(subtitle).font(ADLFont.body(10)).foregroundColor(.adlDim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(hovering ? Color.adlPanel2.opacity(0.6) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(subtitle)
    }
}


/// Marca vermelha na aba que precisa de você (agente terminou ou pediu permissão).
struct AlertBadge: View {
    let reason: AlertCenter.Reason?
    var body: some View {
        if let reason {
            HStack(spacing: 3) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text(reason.label).font(ADLFont.label(9)).foregroundColor(.red)
            }
            .help("Este agente \(reason.label). Abra a aba para limpar.")
        }
    }
}
