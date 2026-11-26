import SwiftUI
import AppKit

/// Seção dedicada aos agentes: quem está rodando, o que faz agora e um menu por agente.
struct AgentsSection: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var bus = AgentEventBus.shared
    @ObservedObject private var perms = PermissionCenter.shared

    private var rooms: [OfficeRoom] {
        OfficeStore.rooms(state: state, bus: bus, allWorkspaces: true).filter {
            $0.tab.cli != .terminal || ($0.tab.role?.isEmpty == false) || $0.tab.teamLeader == true
        }
    }

    var body: some View {
        let list = rooms
        VStack(alignment: .leading, spacing: 4) {
            if list.isEmpty {
                Text("Nenhum agente aberto. Abra um Claude, Codex ou Gemini, ou monte um time inteiro.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { r in AgentRow(room: r) }
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    Text("Novo agente").font(ADLFont.heading(11)).padding(.leading, 8)
                    PopoverMenu(icon: "chevron.down", help: "Abrir um agente") { close in
                        ForEach([LaunchCLI.claude, .codex, .gemini]) { cli in
                            PopRow(title: cli.label, symbol: cli.symbol, close: close) {
                                state.newTab(cli: cli, cwd: state.currentWorkspace.selectedTab.flatMap { state.tab($0)?.cwd })
                            }
                        }
                        PopDivider()
                        PopRow(title: "Time Laya Lab (4 agentes)", symbol: "person.3.sequence", close: close) { LayaTeam.launch(state: state) }
                    }
                }
                .foregroundColor(.adlText)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.adlPanel2))
                Spacer(minLength: 0)
                Button { state.showOffice.toggle() } label: {
                    Label(state.showOffice ? "Fechar Office" : "Peep Office", systemImage: "building.2").font(ADLFont.label(10.5))
                }.buttonStyle(.plain).foregroundColor(.adlGold)
            }
            .padding(.top, 4)
        }
    }
}

private struct AgentRow: View {
    @EnvironmentObject var state: AppState
    let room: OfficeRoom
    @PState private var hovering = false

    private var needs: Bool { if case .needsApproval = room.status { return true }; return false }
    private var dot: Color {
        switch room.status {
        case .offline: .adlDim
        case .needsApproval: .adlTerracotta
        case .idle, .responded: .adlGold
        default: .green
        }
    }
    private var tab: TabModel { room.tab }

    var body: some View {
        HStack(spacing: 8) {
            Button { open() } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().fill(Color(hex: tab.colorHex)).frame(width: 26, height: 26)
                        Image(systemName: tab.cli.symbol).font(.system(size: 11, weight: .semibold)).foregroundColor(.adlWarmWhite)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(dot).frame(width: 9, height: 9).overlay(Circle().stroke(Color.adlPanel, lineWidth: 1.5)).offset(x: 2, y: 2)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text(tab.displayTitle).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                            if tab.teamLeader == true { Image(systemName: "crown.fill").font(.system(size: 8)).foregroundColor(.adlGold) }
                        }
                        Text(needs ? room.status.label : (tab.role?.isEmpty == false ? "\(room.status.label) · \(tab.role!)" : room.status.label))
                            .font(ADLFont.body(10)).foregroundColor(needs ? .adlTerracotta : .adlDim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if needs { Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundColor(.adlTerracotta) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ir para o terminal de \(tab.displayTitle)")

            PopoverMenu(icon: "ellipsis", help: "Menu do agente") { close in
                if let p = PermissionCenter.shared.pending(for: tab.shortID).first {
                    PopRow(title: "Aprovar: \(p.tool)", symbol: "checkmark.circle", close: close) { PermissionCenter.shared.decide(p.id, .allow) }
                    PopRow(title: "Negar", symbol: "xmark.circle", destructive: true, close: close) { PermissionCenter.shared.decide(p.id, .deny) }
                    PopDivider()
                }
                PopRow(title: "Ir para o terminal", symbol: "terminal", close: close) { open() }
                PopRow(title: "Enviar prompt…", symbol: "paperplane", close: close) { sendPrompt() }
                if LayaTeam.lastBriefing[tab.shortID] != nil {
                    PopRow(title: "Reenviar briefing", symbol: "arrow.triangle.2.circlepath", close: close) { LayaTeam.deliverBriefing(state: state, leader: tab) }
                }
                PopRow(title: "Interromper (Ctrl+C)", symbol: "stop.circle", close: close) { state.sessions[tab.id]?.sendRaw("\u{03}") }
                PopDivider()
                PopRow(title: "Renomear…", symbol: "pencil", close: close) { state.renaming = .tab(tab.id) }
                PopRow(title: "Definir papel…", symbol: "person.text.rectangle", close: close) { setRole() }
                PopRow(title: tab.pinned ? "Desafixar" : "Fixar", symbol: "pin", close: close) { state.togglePin(tab.id) }
                PopRow(title: "Duplicar", symbol: "plus.square.on.square", close: close) { state.duplicateTab(tab.id) }
                PopDivider()
                PopRow(title: "Reiniciar…", symbol: "arrow.clockwise", close: close) { restart() }
                PopRow(title: "Fechar agente", symbol: "xmark", destructive: true, close: close) { state.closeTab(tab.id) }
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(needs ? Color.adlTerracotta.opacity(0.10) : (hovering ? Color.adlPanel2.opacity(0.6) : Color.clear)))
        .onHover { hovering = $0 }
        .opacity(room.status == .offline ? 0.6 : 1)
    }

    private func open() {
        state.goTo(tab.id); state.showOffice = false
        state.sessions[tab.id]?.focus()
    }

    private func ask(_ title: String, _ info: String, _ placeholder: String, initial: String = "", ok: String) -> String? {
        let a = NSAlert()
        a.messageText = title; a.informativeText = info
        a.addButton(withTitle: ok); a.addButton(withTitle: "Cancelar")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        f.placeholderString = placeholder; f.stringValue = initial
        a.accessoryView = f
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let t = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func sendPrompt() {
        guard let text = ask("Enviar prompt a \(tab.displayTitle)", "O texto é digitado no terminal do agente e confirmado com Enter.",
                             "ex.: continue de onde parou", ok: "Enviar"),
              let s = state.sessions[tab.id] else { return }
        Task { @MainActor in
            let r = await Readiness.deliver(text, to: s)
            state.flash("\(tab.displayTitle): \(r.message)")
        }
    }

    private func setRole() {
        guard let role = ask("Papel de \(tab.displayTitle)", "Aparece no Office e no `peep list`.", "ex.: Revisor de código",
                             initial: tab.role ?? "", ok: "Salvar") else { return }
        state.updateTab(tab.id) { $0.role = role }
    }

    private func restart() {
        let a = NSAlert()
        a.messageText = "Reiniciar \(tab.displayTitle)?"
        a.informativeText = "O que estiver rodando nele é encerrado e o agente recomeça do zero."
        a.addButton(withTitle: "Reiniciar"); a.addButton(withTitle: "Cancelar")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        state.restartTerminal(tab.id)
    }
}
