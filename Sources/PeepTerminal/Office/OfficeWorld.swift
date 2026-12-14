import SwiftUI
import WebKit

/// Escritório visual (Resources/office/world.html) num WKWebView. O app empurra o estado a cada 0,5 s
/// (`peepOffice.receive`) e recebe cliques: selecionar uma sala ou abrir o terminal dela.
struct OfficeWorldView: NSViewRepresentable {
    @EnvironmentObject var state: AppState
    let allWorkspaces: Bool
    @Binding var selected: String?
    var onFocus: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "peepOffice")
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        if let url = Bundle.module.url(forResource: "world", withExtension: "html", subdirectory: "Resources/office") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        context.coordinator.web = web
        context.coordinator.start()
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) { context.coordinator.parent = self }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "peepOffice")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: OfficeWorldView
        weak var web: WKWebView?
        private var timer: Timer?
        private var ready = false

        init(_ parent: OfficeWorldView) { self.parent = parent }

        func start() {
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.push() }
            }
        }
        func stop() { timer?.invalidate(); timer = nil }

        nonisolated func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated {
                guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
                let id = body["id"] as? String
                switch type {
                case "ready": ready = true; push()
                case "select": parent.selected = id
                case "focus": if let id { parent.onFocus(id) }
                default: break
                }
            }
        }

        /// Estado do escritório em JSON para o desenho (só o que ele precisa; nada de texto de terminal).
        private func push() {
            guard ready, let web else { return }
            let state = parent.state, bus = AgentEventBus.shared
            let rooms = OfficeStore.rooms(state: state, bus: bus, allWorkspaces: parent.allWorkspaces)
            let now = Date()
            let ids = Set(rooms.map(\.tab.shortID))
            let payload: [String: Any] = [
                "now": now.timeIntervalSince1970 * 1000,
                "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                "selected": parent.selected as Any,
                "rooms": rooms.map { r -> [String: Any] in
                    let (icon, text) = Self.bubble(r.status)
                    return [
                        "id": r.tab.shortID, "name": r.tab.title,
                        "ws": r.workspaceID.uuidString, "wsName": r.workspace,
                        "color": String(format: "#%06X", r.tab.colorHex & 0xFFFFFF),
                        "status": r.status == .offline ? "offline" : (r.status.isBusy ? "working" : (Self.isWaiting(r.status) ? "waiting" : "idle")),
                        "bubble": text, "icon": icon,
                        "since": (r.since ?? now).timeIntervalSince1970 * 1000,
                        "leader": r.tab.teamLeader == true || r.tab.emoji == "🎼",
                    ]
                },
                // Delegações e leituras dos últimos 3 s viram envelopes entre as salas
                "flights": bus.recent.suffix(60).filter {
                    ($0.kind == .delegated || $0.kind == .contextRead) && now.timeIntervalSince($0.date) < 3
                        && ids.contains($0.terminal) && ids.contains($0.peer ?? "")
                }.map { e -> [String: Any] in
                    ["id": e.id.uuidString, "from": e.terminal, "to": e.peer ?? "",
                     "kind": e.kind == .delegated ? "delegate" : "read", "at": e.date.timeIntervalSince1970 * 1000]
                },
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            web.evaluateJavaScript("window.peepOffice && peepOffice.receive(\(json))")
        }

        static func isWaiting(_ s: OfficeRoom.Status) -> Bool { if case .needsApproval = s { return true }; return false }

        static func bubble(_ s: OfficeRoom.Status) -> (String, String) {
            switch s {
            case .offline: return ("", "")
            case .idle: return ("☕", "Ocioso")
            case .received: return ("📥", "Recebeu tarefa")
            case .working: return ("⌨️", "Trabalhando")
            case .responded: return ("✅", "Respondeu")
            case .needsApproval(let t): return ("✋", "Aprovar: \(t)")
            case .tool(let t):
                let lower = t.lowercased()
                let icon = lower.contains("write") || lower.contains("edit") ? "✍️"
                    : lower.contains("read") ? "📖" : lower.contains("search") || lower.contains("grep") ? "🔎"
                    : lower.contains("web") ? "🌐" : "🛠️"
                return (icon, t)
            }
        }
    }
}

/// Painel do agente selecionado no escritório visual: quem é, o que faz agora e as últimas ações.
struct OfficeAgentCard: View {
    @EnvironmentObject var state: AppState
    let room: OfficeRoom
    let now: Date
    var onFocus: () -> Void
    var onClose: () -> Void

    var body: some View {
        let names = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.shortID, $0.title) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6).fill(Color(hex: room.tab.colorHex)).frame(width: 26, height: 26)
                    .overlay(Image(systemName: room.tab.cli.symbol).font(.system(size: 11, weight: .semibold)).foregroundColor(.white))
                VStack(alignment: .leading, spacing: 1) {
                    Text(room.tab.displayTitle).font(ADLFont.heading(13)).foregroundColor(.adlText).lineLimit(1)
                    Text("\(room.tab.cli.label) · \(room.workspace)").font(ADLFont.body(10)).foregroundColor(.adlDim)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(.adlDim)
            }
            if let role = room.tab.role, !role.isEmpty {
                Text(role).font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(2)
            }
            HStack(spacing: 6) {
                Image(systemName: room.status.symbol).foregroundColor(.adlGold)
                Text(room.status.label).font(ADLFont.label(11)).foregroundColor(.adlText)
                Spacer()
                if let s = room.since { Text(ago(s, now)).font(ADLFont.body(10)).foregroundColor(.adlDim) }
            }
            if !room.recent.isEmpty {
                Text("ATIVIDADE RECENTE").font(ADLFont.label(9)).tracking(1).foregroundColor(.adlDim).padding(.top, 2)
                ForEach(room.recent.prefix(6)) { e in
                    let d = OfficeStore.describe(e, names: names)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: d.icon).font(.system(size: 9)).foregroundColor(.adlGold).frame(width: 12)
                        Text(d.text).font(ADLFont.body(10)).foregroundColor(.adlText).lineLimit(2)
                        Spacer(minLength: 0)
                        Text(ago(e.date, now)).font(ADLFont.body(9)).foregroundColor(.adlDim)
                    }
                }
            }
            Button(action: onFocus) { Label("Abrir o terminal", systemImage: "terminal") }
                .buttonStyle(ADLButtonStyle()).padding(.top, 2)
        }
        .padding(12)
    }
}
