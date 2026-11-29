import SwiftUI
import AppKit

extension AppState { static let shared = AppState() }

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Rede de segurança: nenhum pipe ou socket fechado do outro lado pode derrubar o app (e os terminais).
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.saveNow()
        AppState.shared.detachAllSessions()
        AppState.shared.stopServers()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PeepTerminalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState.shared
    @StateObject private var productivity = ProductivityCenter.shared

    var body: some Scene {
        // Instância isolada de desenvolvimento (PEEP_SUPPORT_DIR) se identifica no título, para não ser confundida com a do usuário.
        WindowGroup(ProcessInfo.processInfo.environment["PEEP_SUPPORT_DIR"] == nil ? "Peep Terminal" : "Peep Terminal (teste isolado)") {
            RootView()
                .environmentObject(state)
                .environmentObject(state.settings)
                .preferredColorScheme(state.settings.colorScheme)
                .frame(minWidth: 980, minHeight: 600)
                .modifier(ProductivitySheets(state: state, settings: state.settings))
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nova aba (Terminal)") { state.newTab() }.keyboardShortcut("t")
                Button("Novo terminal com opções…") { state.showNewTerminal = true }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Claude com tmux") { state.quickLaunch(.claude) }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                Button("Codex com tmux") { state.quickLaunch(.codex) }
                    .keyboardShortcut("2", modifiers: [.command, .option])
                Menu("Nova aba com…") {
                    ForEach(LaunchCLI.allCases) { cli in
                        Button(cli.label) { state.newTab(cli: cli) }
                    }
                }
                Button("Novo workspace") { state.newWorkspace() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Fechar aba") {
                    if let id = state.currentWorkspace.selectedTab { state.closeTab(id) }
                }.keyboardShortcut("w")
            }
            CommandMenu("Peep") {
                Button("Alternar Grade / Canvas") {
                    state.setMode(state.currentWorkspace.mode == .grid ? .canvas : .grid)
                }.keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Zoom e foco na aba") {
                    state.zoomedTabID = state.zoomedTabID == nil ? state.currentWorkspace.selectedTab : nil
                }.keyboardShortcut(.return, modifiers: [.command])
                .disabled(productivity.showPromptEditor)
                Button("Peep Office") { state.showOffice.toggle() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Mostrar / ocultar barra lateral") { state.showSidebar.toggle() }
                    .keyboardShortcut("\\")
                Divider()
                Button("Sessões do tmux…") { state.showTmuxCenter = true }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Anexar imagem ou arquivo ao terminal…") {
                    if let s = state.activeSession { ImageSender.pickAndInsert(into: s) }
                }.keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Copiar tudo que está na tela") {
                    state.flash(state.activeSession?.copyScreen() == true ? "Tela copiada" : "Nada para copiar")
                }.keyboardShortcut("c", modifiers: [.command, .option])
                Button("Salvar saída do terminal em arquivo…") {
                    if let name = state.activeSession?.exportOutput() { state.flash("Saída salva em \(name)") }
                }.keyboardShortcut("s", modifiers: [.command, .option])
                Divider()
                Button("Buscar no terminal") { state.activeSession?.find(.showFindInterface) }
                    .keyboardShortcut("f")
                Button("Próximo resultado") { state.activeSession?.find(.nextMatch) }
                    .keyboardShortcut("g")
                Button("Resultado anterior") { state.activeSession?.find(.previousMatch) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                Button("Limpar terminal atual") { state.clearActiveTerminal() }
                    .keyboardShortcut("k", modifiers: [.command, .option])
                Button("Limpar todos os terminais") { state.clearAllTerminals() }
                    .keyboardShortcut("k", modifiers: [.command, .option, .shift])
                Divider()
                Button("Peep AI (chat)") { state.showAIChat = true }.keyboardShortcut("k")
                Button("Image Studio") { state.showImageStudio = true }.keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Gravar voz no terminal ativo") { state.voice.toggle() }
                    .keyboardShortcut("v", modifiers: [.command, .option])
                Button("Copiar último ditado (Handy)") { state.voice.copyLastDictation() }
                    .keyboardShortcut("c", modifiers: [.control, .command])
                Button("Colar último ditado no terminal (Handy)") { state.voice.pasteLastDictation() }
                    .keyboardShortcut("v", modifiers: [.control, .command])
                Divider()
                Button("Editor de prompt") { productivity.openPromptEditor(state) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Explicar saída do terminal") { productivity.explain(state) }
                    .keyboardShortcut("x", modifiers: [.command, .shift])
                    .disabled(productivity.sheet != nil && !productivity.showExplain)
                Button("Atalhos") { productivity.openShortcuts() }
                    .keyboardShortcut("/")
                Divider()
                Button("Instalar skill de orquestração no Claude Code") {
                    state.flash(Orchestrator.installForClaudeCode())
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Procurar atualizações…") { UpdateCenter.shared.checkNow() }
                Button("Versão e roadmap") { UpdateCenter.shared.openAbout() }
            }
            CommandGroup(replacing: .help) {
                Button("Manual do Peep Terminal") { ManualOpener.open() }
                Button("Novidades e roadmap") { UpdateCenter.shared.openRoadmap() }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(state)
                .environmentObject(state.settings)
                .preferredColorScheme(state.settings.colorScheme)
        }
    }
}

enum ManualOpener {
    static func open() {
        if let url = Bundle.module.url(forResource: "manual", withExtension: "html", subdirectory: "Resources") {
            NSWorkspace.shared.open(url)
        }
    }
}
