import SwiftUI
import AppKit

/// Peep Office: o andar dos agentes. Uma sala por terminal, com o que cada um está fazendo agora
/// e o histórico do time. Só observa; clicar numa sala leva ao terminal.
struct OfficeView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var bus = AgentEventBus.shared
    @AppStorage("office.allWorkspaces") private var allWorkspaces = true
    @AppStorage("office.visual") private var visual = true     // escritório desenhado (padrão) ou lista de salas
    @PState private var selectedRoom: String? = nil
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    var body: some View {
        // Relógio de 1 s: "há 12 s" e o fim do estado "usando ferramenta" sem novo evento.
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let rooms = OfficeStore.rooms(state: state, bus: bus, allWorkspaces: allWorkspaces)
            VStack(spacing: 0) {
                header(rooms)
                Rectangle().fill(Color.adlStroke).frame(height: 1)
                // Janela estreita: o histórico sai e as salas ficam com todo o espaço.
                // Larga: relatórios + histórico na coluna direita. Estreita: relatórios numa faixa abaixo das salas.
                GeometryReader { geo in
                    let ids = allWorkspaces ? state.workspaces.map(\.id) : [state.selectedWorkspaceID]
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            if visual && !rooms.isEmpty {
                                OfficeWorldView(allWorkspaces: allWorkspaces, selected: $selectedRoom) { id in
                                    if let r = rooms.first(where: { $0.tab.shortID == id }) { focus(r) }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    activityHUD(rooms: rooms, now: ctx.date)
                                        .padding(14)
                                }
                            } else {
                                floor(rooms, now: ctx.date)
                                    .overlay(alignment: .bottomLeading) {
                                        if !rooms.isEmpty {
                                            activityHUD(rooms: rooms, now: ctx.date)
                                                .padding(14)
                                        }
                                    }
                            }
                            if geo.size.width <= 820 {
                                ScrollView { PermissionPanel(onFocus: { tid in if let r = rooms.first(where: { $0.tab.shortID == tid }) { focus(r) } }) }
                                    .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                                Rectangle().fill(Color.adlStroke).frame(height: 1)
                                OfficeReportsPanel(workspaceIDs: ids).frame(height: 170).background(Color.adlPanel.opacity(0.5))
                            }
                        }
                        if geo.size.width > 820 {
                            Rectangle().fill(Color.adlStroke).frame(width: 1)
                            VStack(spacing: 0) {
                                ScrollView { PermissionPanel(onFocus: { tid in if let r = rooms.first(where: { $0.tab.shortID == tid }) { focus(r) } }) }
                                    .frame(maxHeight: min(geo.size.height * 0.45, 360)).fixedSize(horizontal: false, vertical: true)
                                if let id = selectedRoom, let r = rooms.first(where: { $0.tab.shortID == id }) {
                                    OfficeAgentCard(room: r, now: ctx.date, onFocus: { focus(r) }, onClose: { selectedRoom = nil })
                                    Rectangle().fill(Color.adlStroke).frame(height: 1)
                                }
                                OfficeReportsPanel(workspaceIDs: ids).frame(height: max(150, geo.size.height * 0.3))
                                Rectangle().fill(Color.adlStroke).frame(height: 1)
                                log(now: ctx.date)
                            }
                            .background(Color.adlPanel.opacity(0.5))
                            .frame(width: min(320, geo.size.width * 0.3))
                        }
                    }
                }
            }
        }
        .background(Color.adlBG)
    }

    // MARK: Cabeçalho
    private func header(_ rooms: [OfficeRoom]) -> some View {
        let busy = rooms.filter { $0.status.isBusy }.count
        let idle = rooms.filter { !$0.status.isBusy && $0.status != .offline }.count
        let off = rooms.filter { $0.status == .offline }.count
        return HStack(spacing: 14) {
            Image(systemName: "building.2.fill").foregroundColor(.adlGold)
            VStack(alignment: .leading, spacing: 1) {
                Text("Peep Office").font(ADLFont.title(16)).foregroundColor(.adlText)
                Text("Uma sala por terminal. O mapa só observa; use Time Laya Lab para abrir agentes.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim)
            }
            Spacer()
            stat("\(busy)", "trabalhando", .adlTerracotta)
            stat("\(idle)", "ociosos", .adlGold)
            stat("\(off)", "encerrados", .adlDim)
            if !PermissionCenter.shared.pending.isEmpty { stat("\(PermissionCenter.shared.pending.count)", "aguardando você", .adlTerracotta) }
            Picker("", selection: $visual) {
                Label("Visual", systemImage: "building.2").tag(true)
                Label("Lista", systemImage: "square.grid.2x2").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 150)
            .help("Visual: o escritório desenhado. Lista: cartões por sala.")
            Button { LayaTeam.launch(state: state) } label: {
                Label("Time Laya Lab", systemImage: "person.3.sequence")
            }
            .buttonStyle(ADLButtonStyle())
            .help("Abre 4 agentes Claude (líder, analista, redator, construtor) na pasta do projeto Laya e entrega o briefing")
            Button { DemoSimulator.start(state: state) } label: {
                Label(DemoSimulator.running ? "Simulando…" : "Simular um time", systemImage: "play.circle")
            }
            .buttonStyle(ADLButtonStyle(prominent: rooms.isEmpty)).disabled(DemoSimulator.running)
            .help("Monta um time de demonstração (sem IA, sem custo) para ver o Office, os cabos e um relatório funcionando")
            Toggle("Todos os workspaces", isOn: $allWorkspaces).toggleStyle(.switch).controlSize(.small)
                .font(ADLFont.label(11))
            Button { state.showOffice = false } label: { Label("Voltar aos terminais", systemImage: "rectangle.split.2x2") }
                .buttonStyle(ADLButtonStyle(prominent: false)).keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.adlPanel)
    }

    private func stat(_ n: String, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(n).font(ADLFont.heading(13)).foregroundColor(.adlText)
            Text(label).font(ADLFont.body(11)).foregroundColor(.adlDim)
        }
    }

    // MARK: HUD de atividade e flashes de comunicação entre agentes
    @ViewBuilder
    private func activityHUD(rooms: [OfficeRoom], now: Date) -> some View {
        let names = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.shortID, $0.title) }, uniquingKeysWith: { a, _ in a })
        let recentLink = bus.recent.reversed().first { e in
            (e.kind == .delegated || e.kind == .contextRead)
                && e.peer != nil
                && now.timeIntervalSince(e.date) <= 4.0
        }
        let busyRooms = rooms.filter { $0.status.isBusy }
        let activeProjects: [String] = {
            var seen = Set<String>(), out: [String] = []
            for r in busyRooms {
                if seen.insert(r.workspace).inserted { out.append(r.workspace) }
            }
            return out
        }()

        let isFlash = recentLink != nil
        let text: String = {
            if let link = recentLink, let peer = link.peer {
                let from = names[link.terminal] ?? link.terminal
                let to = names[peer] ?? peer
                let extra = link.detail.map { " · \($0)" } ?? ""
                return "\(from) → \(to)\(extra)"
            }
            if !busyRooms.isEmpty {
                let proj = activeProjects.isEmpty ? "" : "  ·  " + activeProjects.prefix(2).joined(separator: " + ")
                return "\(busyRooms.count) em atividade\(proj)"
            }
            return "Aguardando atividade"
        }()

        HStack(spacing: 7) {
            Circle()
                .fill(isFlash ? Color.adlTerracotta : (busyRooms.isEmpty ? Color.adlDim : Color.adlGold))
                .frame(width: 7, height: 7)
            if isFlash {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.adlGold)
            }
            Text(text)
                .font(ADLFont.heading(11.5))
                .foregroundColor(.adlText)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .background(Color.adlPanel.opacity(0.75))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(isFlash ? Color.adlGold : Color.adlStroke, lineWidth: isFlash ? 1.5 : 1))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .animation(.easeInOut(duration: 0.2), value: text)
        .allowsHitTesting(false)
    }

    // MARK: Andar
    @ViewBuilder private func floor(_ rooms: [OfficeRoom], now: Date) -> some View {
        if rooms.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "door.left.hand.open").font(.system(size: 30, weight: .light)).foregroundColor(.adlDim)
                Text("Nenhuma sala ainda").font(ADLFont.heading(14)).foregroundColor(.adlText)
                Text("Abra um terminal com Claude, Codex ou Gemini para a primeira sala aparecer.")
                    .font(ADLFont.body(12)).foregroundColor(.adlDim)
                HStack {
                    Button { DemoSimulator.start(state: state) } label: { Label("Simular um time", systemImage: "play.circle") }
                        .buttonStyle(ADLButtonStyle())
                    Button { state.showOffice = false; state.newTab(cli: .claude) } label: { Label("Abrir agente Claude", systemImage: "plus") }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                let groups = Dictionary(grouping: rooms, by: \.workspace)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groups.keys.sorted(), id: \.self) { name in
                        VStack(alignment: .leading, spacing: 10) {
                            if allWorkspaces { SectionLabel(number: "▦", title: name) }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                                ForEach(groups[name]!) { r in
                                    RoomCard(room: r, now: now, animate: !reduceMotion) { focus(r) }
                                }
                            }
                        }
                    }
                    Text("Atividade de tela é estimada pela saída do terminal. Ferramentas e respostas concluídas vêm dos hooks do Claude Code; subagentes internos das CLIs não aparecem.")
                        .font(ADLFont.body(10)).foregroundColor(.adlDim)
                }
                .padding(18)
            }
        }
    }

    private func focus(_ r: OfficeRoom) {
        state.selectedWorkspaceID = r.workspaceID
        state.mutateWorkspace(r.workspaceID) { $0.selectedTab = r.id }
        state.showOffice = false
        state.sessions[r.id]?.focus()
    }

    // MARK: Histórico
    private func log(now: Date) -> some View {
        let names = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.shortID, $0.title) }, uniquingKeysWith: { a, _ in a })
        let events = bus.recent.filter { ![.screenActive, .screenQuiet].contains($0.kind) }.suffix(80).reversed()
        return VStack(alignment: .leading, spacing: 0) {
            Text("HISTÓRICO DO TIME").font(ADLFont.label(10)).tracking(1).foregroundColor(.adlDim)
                .padding(.horizontal, 14).padding(.vertical, 10)
            Rectangle().fill(Color.adlStroke).frame(height: 1)
            if events.isEmpty {
                Text("Os próximos eventos aparecem aqui: tarefas entregues, ferramentas usadas, respostas concluídas.")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim).padding(14)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(events)) { e in
                            let d = OfficeStore.describe(e, names: names)
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: d.icon).font(.system(size: 11)).foregroundColor(.adlGold).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.text).font(ADLFont.body(11)).foregroundColor(.adlText).fixedSize(horizontal: false, vertical: true)
                                    Text(ago(e.date, now)).font(ADLFont.body(9)).foregroundColor(.adlDim)
                                }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 7)
                        }
                    }
                }
            }
        }
    }
}

func ago(_ d: Date, _ now: Date) -> String {
    let s = Int(now.timeIntervalSince(d))
    switch s {
    case ..<5: return "agora"
    case ..<60: return "há \(s) s"
    case ..<3600: return "há \(s / 60) min"
    default: return "há \(s / 3600) h"
    }
}

/// A sala: piso, mesa e o agente com uma luz de estado. Ocupado pulsa (sem animação com "reduzir movimento").
private struct RoomCard: View {
    let room: OfficeRoom
    let now: Date
    let animate: Bool
    let action: () -> Void
    @PState private var hovering = false

    private var tint: Color { Color(hex: room.tab.colorHex) }
    private var statusColor: Color {
        switch room.status {
        case .offline: .adlDim
        case .idle, .responded: .adlGold
        case .needsApproval: .adlTerracotta
        default: .adlTerracotta
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                scene
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(room.tab.displayTitle).font(ADLFont.heading(13)).foregroundColor(.adlText).lineLimit(1)
                        Spacer()
                        Text(room.tab.cli.label).font(ADLFont.label(9)).tracking(0.6)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundColor(.adlGold).overlay(Capsule().stroke(Color.adlGold.opacity(0.45)))
                    }
                    if let role = room.tab.role, !role.isEmpty {
                        Text(role).font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: room.status.symbol).font(.system(size: 11)).foregroundColor(statusColor)
                        Text(room.status.label).font(ADLFont.label(11)).foregroundColor(.adlText).lineLimit(1)
                        Spacer()
                        if let s = room.since { Text(ago(s, now)).font(ADLFont.body(10)).foregroundColor(.adlDim) }
                    }
                    HStack(spacing: 10) {
                        Label("\(room.tools)", systemImage: "hammer").help("Ferramentas usadas (hook da CLI)")
                        Label("\(room.delegations)", systemImage: "arrow.right.circle").help("Tarefas delegadas")
                        Spacer()
                        Text(room.tab.shortID).font(.system(size: 9, design: .monospaced))
                    }
                    .font(ADLFont.body(10)).foregroundColor(.adlDim)
                }
                .padding(12)
            }
            .background(Color.adlPanel)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(hovering ? tint : Color.adlStroke, lineWidth: hovering ? 1.5 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Ir para o terminal \(room.tab.displayTitle)")
        .opacity(room.status == .offline ? 0.6 : 1)
    }

    /// Ilustração da sala desenhada com formas: parede, piso em perspectiva, mesa, monitor e o agente.
    private var scene: some View {
        ZStack {
            LinearGradient(colors: [tint.opacity(0.22), Color.adlPanel2], startPoint: .top, endPoint: .bottom)
            // Piso em perspectiva
            Canvas { ctx, size in
                let horizon = size.height * 0.58
                var floor = Path()
                floor.move(to: CGPoint(x: 0, y: horizon)); floor.addLine(to: CGPoint(x: size.width, y: horizon))
                floor.addLine(to: CGPoint(x: size.width, y: size.height)); floor.addLine(to: CGPoint(x: 0, y: size.height))
                ctx.fill(floor, with: .color(Color.adlBG.opacity(0.55)))
                for i in 0...8 {
                    let x = size.width * CGFloat(i) / 8
                    var p = Path(); p.move(to: CGPoint(x: size.width / 2 + (x - size.width / 2) * 0.35, y: horizon))
                    p.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(p, with: .color(Color.adlStroke.opacity(0.6)), lineWidth: 0.6)
                }
            }
            // Mesa + monitor
            VStack(spacing: 0) {
                Spacer()
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.adlStroke).frame(width: 120, height: 8).offset(y: -4)
                    RoundedRectangle(cornerRadius: 4).fill(Color.adlBG)
                        .frame(width: 46, height: 30)
                        .overlay(monitorGlow)
                        .offset(x: 26, y: -12)
                }
                .padding(.bottom, 18)
            }
            // Agente
            agent.offset(x: -24, y: 4)
            // Luz de estado
            VStack { HStack { Spacer(); StatusLight(color: statusColor, pulse: animate && room.status.isBusy) }; Spacer() }
                .padding(10)
        }
        .frame(height: 112)
        .clipped()
    }

    private var monitorGlow: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(room.status.isBusy ? tint : Color.adlDim.opacity(0.5))
                    .frame(width: CGFloat([24, 16, 20][i]), height: 2)
            }
        }
        .padding(5)
    }

    private var agent: some View {
        ZStack {
            Circle().fill(tint).frame(width: 34, height: 34)
            Image(systemName: room.tab.cli.symbol).font(.system(size: 14, weight: .semibold)).foregroundColor(.adlWarmWhite)
        }
        .overlay(alignment: .topTrailing) {
            if room.tab.emoji == "🎼" || room.tab.teamLeader == true {
                Image(systemName: "crown.fill").font(.system(size: 10)).foregroundColor(.adlGold).offset(x: 4, y: -6)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
    }
}

private struct StatusLight: View {
    let color: Color
    let pulse: Bool
    @PState private var on = false

    var body: some View {
        ZStack {
            if pulse {
                Circle().fill(color.opacity(0.35)).frame(width: on ? 18 : 9, height: on ? 18 : 9)
                    .opacity(on ? 0 : 1)
            }
            Circle().fill(color).frame(width: 9, height: 9)
        }
        .frame(width: 18, height: 18)
        .onAppear {
            guard pulse else { return }
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { on = true }
        }
    }
}
