import AppKit
import Combine

/// Avisa quando um agente (Claude Code, pelos hooks) termina um turno ou pede permissão e você não está olhando:
/// toca um som, marca a aba e, se você estiver parado, leva a tela até ela.
/// Ideia dos mods `som` e `alerta` do repositório claude-mods; aqui usa o barramento de eventos do app.
@MainActor
final class AlertCenter: ObservableObject {
    static let shared = AlertCenter()

    enum Reason: String { case finished, permission
        var label: String { self == .finished ? "terminou" : "pede permissão" }
    }

    /// Abas que precisam de você, com o motivo. Some quando você abre a aba.
    @Published private(set) var attention: [UUID: Reason] = [:]

    weak var state: AppState?
    private var promptStart: [String: Date] = [:]        // id curto do terminal → início do turno
    private var lastInput = Date()
    private var bag = Set<AnyCancellable>()

    /// Segundos sem digitar/clicar para a tela poder trocar sozinha (modo "trocar").
    static let idleSeconds: TimeInterval = 6

    func attach(to state: AppState) {
        self.state = state
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .scrollWheel]) { [weak self] e in
            self?.lastInput = Date()
            return e
        }
        // Abrir a aba (por qualquer caminho) limpa a marca.
        state.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.clearVisible() }
        }.store(in: &bag)
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clearVisible() }
        }
    }

    func isMarked(_ tab: UUID) -> Bool { attention[tab] != nil }

    // MARK: Eventos

    func handle(_ ev: AgentEvent) {
        guard let state else { return }
        let s = state.settings
        switch ev.kind {
        case .promptConfirmed:
            promptStart[ev.terminal] = ev.date
        case .responseCompleted:
            let started = promptStart.removeValue(forKey: ev.terminal)
            // Respostas rápidas não incomodam (mesmo critério do mod `som`: 10 s por padrão).
            guard let started, ev.date.timeIntervalSince(started) >= Double(s.alertMinSeconds) else { return }
            notify(terminal: ev.terminal, reason: .finished, sound: "Glass")
        case .permissionRequested:
            notify(terminal: ev.terminal, reason: .permission, sound: "Sosumi")
        default:
            break
        }
    }

    private func notify(terminal: String, reason: Reason, sound: String) {
        guard let state, let tab = state.workspaces.flatMap(\.tabs).first(where: { $0.shortID == terminal }) else { return }
        let s = state.settings
        guard s.alertMode != "off" || s.alertSound else { return }

        let watching = NSApp.isActive && isSelected(tab.id)
        guard !watching else { return }      // você já está olhando: sem aviso

        if s.alertSound { play(sound) }
        guard s.alertMode != "off" else { return }
        attention[tab.id] = reason
        if !NSApp.isActive { NSApp.requestUserAttention(reason == .permission ? .criticalRequest : .informationalRequest) }

        // Só troca a tela se você está com o Peep na frente e parado: nunca no meio da digitação.
        if s.alertMode == "trocar", NSApp.isActive, Date().timeIntervalSince(lastInput) >= Self.idleSeconds {
            state.goTo(tab.id)
            clearVisible()
        }
    }

    private func isSelected(_ id: UUID) -> Bool {
        state?.currentWorkspace.selectedTab == id
    }

    private func clearVisible() {
        guard NSApp.isActive, !attention.isEmpty, let sel = state?.currentWorkspace.selectedTab,
              attention[sel] != nil else { return }
        attention[sel] = nil
    }

    func play(_ name: String) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { NSSound.beep(); return }
        sound.stop()
        sound.play()
    }

    /// Para o botão "Testar" dos Ajustes.
    func test() { play("Glass") }
}
