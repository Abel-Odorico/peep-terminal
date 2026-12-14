import SwiftUI
import AppKit

// MARK: Infra

/// Botão da barra de abas que abre um painel (popover) com as cores do tema.
struct ToolbarPopover<Content: View>: View {
    let icon: String
    var help: String = ""
    var active: Bool = false
    var width: CGFloat = 320
    @ViewBuilder var content: (_ close: @escaping () -> Void) -> Content
    @PState private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: icon).foregroundColor(active || open ? .adlGold : .adlText)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain).help(help)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) { content { open = false } }
                .padding(12).frame(width: width, alignment: .leading)
                .background(Color.adlBG)
        }
    }
}

struct PopHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(title.uppercased()).font(ADLFont.label(9.5)).tracking(1).foregroundColor(.adlDim)
            Spacer()
            if let trailing { Text(trailing).font(ADLFont.label(9.5)).foregroundColor(.adlDim) }
        }
        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 2)
    }
}

struct PopNote: View {
    let text: String
    var body: some View {
        Text(text).font(ADLFont.body(10.5)).foregroundColor(.adlDim)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }
}

/// Roda um programa fora da thread principal e devolve a saída.
enum ToolShell {
    static func run(_ path: String, _ args: [String]) async -> (out: String, code: Int32) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
                p.environment = env
                let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
                do { try p.run() } catch { cont.resume(returning: ("", -1)); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: (String(data: data, encoding: .utf8) ?? "", p.terminationStatus))
            }
        }
    }

    static var toolsDir: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin").path }
}

extension AppState {
    /// Abre um terminal novo e executa um comando nele assim que o shell estiver pronto.
    func runInNewTab(_ command: String, title: String, cwd: String? = nil) {
        let tab = newTab(title: title, cwd: cwd)
        func attempt(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                if let s = self.sessions[tab.id], s.running { s.sendRaw(command + "\r") }
                else if n < 20 { attempt(n + 1) }
            }
        }
        attempt(0)
    }

    /// Terminais rodando no workspace atual.
    var workspaceSessions: [TerminalSession] {
        currentWorkspace.tabs.filter { $0.kind == .terminal }.compactMap { sessions[$0.id] }.filter { $0.running }
    }

    /// Envia o mesmo texto/teclas para todos os terminais do workspace. Devolve quantos receberam.
    @discardableResult
    func broadcast(_ raw: String) -> Int {
        let targets = workspaceSessions
        targets.forEach { $0.sendRaw(raw) }
        return targets.count
    }
}

// MARK: Grupo de ferramentas

struct ToolbarTools: View {
    var body: some View {
        HStack(spacing: 12) {
            SmartSkillsTool()
            SSHTool()
            NetworkTool()
            BroadcastTool()
            QuickSnippetsTool()
            FontSizeTool()
        }
    }
}

// MARK: SSH, SFTP e túneis (inspirado no fluxo de hosts de clientes SSH)

enum SSHConfig {
    /// Hosts nomeados em ~/.ssh/config (ignora curingas).
    static func hosts() -> [String] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh/config")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var out: [String] = []
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("host ") else { continue }
            for name in t.dropFirst(5).split(separator: " ") where !name.contains("*") && !name.contains("?") {
                if !out.contains(String(name)) { out.append(String(name)) }
            }
        }
        return out
    }
}

struct SSHTool: View {
    @EnvironmentObject var state: AppState
    @PState private var localPort = "15432"
    @PState private var dest = "localhost:5432"
    @PState private var via = ""

    var body: some View {
        ToolbarPopover(icon: "server.rack", help: "SSH: conectar, SFTP e túneis de porta", width: 340) { close in
            let creds = CredentialStore.load().filter { $0.kind == .ssh || $0.kind == .sftp }
            let configHosts = SSHConfig.hosts()
            PopHeader(title: "Conectar", trailing: "\(creds.count + configHosts.count) hosts")
            if creds.isEmpty && configHosts.isEmpty {
                PopNote(text: "Nenhum host ainda. Cadastre em Credenciais (fica no Keychain) ou em ~/.ssh/config.")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(creds, id: \.id) { c in
                        if let cmd = c.connectCommand {
                            hostRow(c.title, c.kind == .sftp ? "folder.badge.gearshape" : "terminal", sub: c.kind.label) {
                                close(); state.runInNewTab(cmd, title: c.title)
                            } sftp: { nil }
                        }
                    }
                    ForEach(configHosts, id: \.self) { h in
                        hostRow(h, "terminal", sub: "~/.ssh/config") {
                            close(); state.runInNewTab("ssh \(h)", title: h)
                        } sftp: {
                            { close(); state.runInNewTab("sftp \(h)", title: "sftp \(h)") }
                        }
                    }
                }
            }
            .frame(maxHeight: 220)

            PopDivider()
            PopHeader(title: "Túnel de porta (ssh -L)")
            PopNote(text: "Acessa no seu Mac um serviço que só existe no servidor. Ex.: Postgres remoto em localhost:15432.")
            HStack(spacing: 6) {
                TextField("porta local", text: $localPort).frame(width: 74)
                Image(systemName: "arrow.right").foregroundColor(.adlDim)
                TextField("destino host:porta", text: $dest)
            }
            .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
            HStack(spacing: 6) {
                TextField("via (host do ssh)", text: $via)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
                Button("Abrir túnel") {
                    close()
                    state.runInNewTab("ssh -N -L \(localPort):\(dest) \(via)", title: "Túnel :\(localPort)")
                }
                .buttonStyle(ADLButtonStyle())
                .disabled(Int(localPort) == nil || !dest.contains(":") || via.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !configHosts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(configHosts, id: \.self) { h in
                            Button(h) { via = h }.buttonStyle(.plain).font(ADLFont.label(10))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(via == h ? Color.adlGold.opacity(0.25) : Color.adlPanel2))
                        }
                    }
                }
            }
            PopDivider()
            PopRow(title: "Gerenciar credenciais…", symbol: "key", close: close) {
                NotificationCenter.default.post(name: .peepOpenSheet, object: "credentials")
            }
        }
    }

    @ViewBuilder
    private func hostRow(_ title: String, _ icon: String, sub: String, open: @escaping () -> Void,
                         sftp: () -> (() -> Void)?) -> some View {
        let sftpAction = sftp()
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(systemName: icon).frame(width: 18).foregroundColor(.adlGold)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                        Text(sub).font(ADLFont.body(10)).foregroundColor(.adlDim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let sftpAction {
                Button("SFTP", action: sftpAction).buttonStyle(.plain).font(ADLFont.label(10))
                    .foregroundColor(.adlDim).help("Abrir uma sessão de arquivos (sftp)")
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
    }
}

extension Notification.Name {
    static let peepOpenSheet = Notification.Name("peepOpenSheet")
}

// MARK: Rede: Tailscale + portas em uso

struct ListenPort: Identifiable, Hashable {
    let port: Int
    let pid: Int32
    let command: String
    let address: String
    var id: String { "\(pid):\(port)" }

    static func parse(_ s: String) -> [ListenPort] {
        var seen = Set<String>(), out: [ListenPort] = []
        for line in s.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: " ", omittingEmptySubsequences: true)
            guard cols.count >= 9, let pid = Int32(cols[1]) else { continue }
            let name = cols[8]
            guard let colon = name.lastIndex(of: ":"), let port = Int(name[name.index(after: colon)...]) else { continue }
            let key = "\(pid):\(port)"
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(ListenPort(port: port, pid: pid,
                                  command: String(cols[0]).replacingOccurrences(of: "\\x20", with: " "),
                                  address: String(name[..<colon])))
        }
        return out.sorted { $0.port < $1.port }
    }
}

struct TailscaleInfo {
    var connected = false
    var state = ""
    var me = ""
    var ip = ""
    var tailnet = ""
    var online = 0
    var total = 0
    var rxRate: Double = 0
    var txRate: Double = 0
    var flowing = false
    var missing = false

    static func parse(_ json: String, code: Int32) -> TailscaleInfo {
        var t = TailscaleInfo()
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            t.missing = code == 2
            t.state = code == 2 ? "Tailscale não encontrado" : "Sem resposta"
            return t
        }
        t.connected = o["connected"] as? Bool ?? false
        t.state = o["state"] as? String ?? ""
        t.me = o["self"] as? String ?? ""
        t.ip = o["ip"] as? String ?? ""
        t.tailnet = o["tailnet"] as? String ?? ""
        t.online = o["peers_online"] as? Int ?? 0
        t.total = o["peers_total"] as? Int ?? 0
        t.rxRate = o["rx_rate"] as? Double ?? 0
        t.txRate = o["tx_rate"] as? Double ?? 0
        t.flowing = o["flowing"] as? Bool ?? false
        return t
    }
}

func humanBytes(_ v: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(v), countStyle: .binary)
}

struct NetworkTool: View {
    @EnvironmentObject var state: AppState
    @PState private var ts: TailscaleInfo?
    @PState private var ports: [ListenPort] = []
    @PState private var loading = false

    var body: some View {
        ToolbarPopover(icon: "network", help: "Rede: Tailscale e portas em uso no Mac", width: 360) { close in
            PopHeader(title: "Tailscale", trailing: loading ? "medindo…" : nil)
                .onAppear { refresh() }
            tailscaleCard
            HStack(spacing: 8) {
                Button("Monitor ao vivo") { close(); state.runInNewTab("peep-tailscale --watch", title: "Tailscale") }
                Button("Atualizar") { refresh() }
            }
            .buttonStyle(ADLButtonStyle(prominent: false)).disabled(loading)

            PopDivider()
            PopHeader(title: "Portas escutando", trailing: "\(ports.count)")
            if ports.isEmpty && !loading { PopNote(text: "Nenhum serviço local escutando em TCP.") }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ports) { p in portRow(p) }
                }
            }
            .frame(maxHeight: 230)
        }
    }

    @ViewBuilder private var tailscaleCard: some View {
        if let t = ts {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(t.connected ? (t.flowing ? Color.green : Color.adlGold) : Color.adlTerracotta)
                    .frame(width: 9, height: 9).padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.connected ? "Conectado · \(t.me)" : (t.missing ? "Tailscale não instalado" : "Desconectado (\(t.state))"))
                        .font(ADLFont.heading(12.5)).foregroundColor(.adlText)
                    if t.connected {
                        Text("\(t.ip) · \(t.online) de \(t.total) pares online").font(ADLFont.body(10.5)).foregroundColor(.adlDim)
                            .textSelection(.enabled)
                        Text(t.flowing ? "Dados trafegando: ↓ \(humanBytes(t.rxRate))/s  ↑ \(humanBytes(t.txRate))/s"
                                       : "Sem tráfego nos últimos 3 s")
                            .font(ADLFont.body(10.5)).foregroundColor(t.flowing ? .adlText : .adlDim)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.adlPanel))
        } else {
            PopNote(text: "Consultando o Tailscale…")
        }
    }

    private func portRow(_ p: ListenPort) -> some View {
        HStack(spacing: 8) {
            Text(":\(p.port)").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundColor(.adlGold)
                .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(p.command).font(ADLFont.heading(11.5)).foregroundColor(.adlText).lineLimit(1)
                Text("pid \(p.pid) · \(p.address)").font(ADLFont.body(9.5)).foregroundColor(.adlDim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { NSWorkspace.shared.open(URL(string: "http://localhost:\(p.port)")!) } label: { Image(systemName: "safari") }
                .buttonStyle(.plain).help("Abrir http://localhost:\(p.port)")
            Button {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString("localhost:\(p.port)", forType: .string)
                state.flash("localhost:\(p.port) copiado")
            } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.plain).help("Copiar endereço")
            Button { kill(p) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.plain).foregroundColor(.adlTerracotta).help("Encerrar o processo \(p.command)")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 4).padding(.vertical, 5)
    }

    private func kill(_ p: ListenPort) {
        let a = NSAlert()
        a.messageText = "Encerrar \(p.command) (porta \(p.port))?"
        a.informativeText = "O processo \(p.pid) recebe o sinal para fechar. O que estiver rodando nele para."
        a.addButton(withTitle: "Encerrar"); a.addButton(withTitle: "Cancelar")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Darwin.kill(p.pid, SIGTERM)
        state.flash("\(p.command) encerrado")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            refresh()
        }
    }

    private func refresh() {
        guard !loading else { return }
        loading = true
        Task {
            let lsof = await ToolShell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"])
            ports = ListenPort.parse(lsof.out)
            let script = ToolShell.toolsDir + "/peep-tailscale"
            let r = await ToolShell.run("/usr/bin/python3", [script, "--json"])
            ts = TailscaleInfo.parse(r.out, code: r.code)
            loading = false
        }
    }
}

// MARK: Transmitir para todos os terminais (multi-exec)

struct BroadcastTool: View {
    @EnvironmentObject var state: AppState
    @PState private var text = ""
    @PState private var pressEnter = true

    var body: some View {
        ToolbarPopover(icon: "dot.radiowaves.left.and.right", help: "Transmitir: o mesmo comando em todos os terminais do workspace", width: 330) { close in
            let n = state.workspaceSessions.count
            PopHeader(title: "Enviar para todos", trailing: "\(n) terminais")
            PopNote(text: "Digita o mesmo comando em todos os terminais abertos deste workspace (útil para vários servidores).")
            TextField("ex.: git pull", text: $text)
                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                .onSubmit { send(close) }
            Toggle("Apertar Enter depois", isOn: $pressEnter).toggleStyle(.checkbox).font(ADLFont.body(11.5))
            HStack {
                Button("Enviar para \(n)") { send(close) }.buttonStyle(ADLButtonStyle()).disabled(text.isEmpty || n == 0)
                Spacer()
            }
            PopDivider()
            PopRow(title: "Ctrl+C em todos (interromper)", symbol: "stop.circle", close: close) {
                state.flash("Ctrl+C enviado a \(state.broadcast("\u{03}"))")
            }
            PopRow(title: "Limpar a tela de todos", symbol: "eraser", close: close) { state.clearAllTerminals() }
        }
    }

    private func send(_ close: () -> Void) {
        guard !text.isEmpty else { return }
        let n = state.broadcast(text + (pressEnter ? "\r" : ""))
        state.flash("Enviado para \(n) terminais")
        text = ""; close()
    }
}

// MARK: Snippets rápidos

struct QuickSnippetsTool: View {
    @EnvironmentObject var state: AppState
    @PState private var query = ""

    var body: some View {
        ToolbarPopover(icon: "text.append", help: "Snippets rápidos: cola no terminal atual", width: 320) { close in
            let list = state.snippets
                .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.body.localizedCaseInsensitiveContains(query) }
                .sorted { ($0.uses ?? 0, $1.title) > ($1.uses ?? 0, $0.title) }
            TextField("Buscar snippet…", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list.prefix(30)) { sn in
                        Button {
                            close()
                            state.activeSession?.typeText(sn.body)
                            if let i = state.snippets.firstIndex(where: { $0.id == sn.id }) {
                                state.snippets[i].uses = (state.snippets[i].uses ?? 0) + 1
                                state.snippets[i].lastUsed = Date()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(sn.emoji ?? "") \(sn.title)").font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                                Text(sn.body).font(.system(size: 10, design: .monospaced)).foregroundColor(.adlDim).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6).padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 280)
            PopNote(text: "Cola sem apertar Enter: confira e rode. {{variáveis}} vão como estão.")
            PopRow(title: "Abrir a biblioteca…", symbol: "books.vertical", close: close) {
                NotificationCenter.default.post(name: .peepOpenSheet, object: "snippets")
            }
        }
    }
}

// MARK: Tamanho da fonte

struct FontSizeTool: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        ToolbarPopover(icon: "textformat.size", help: "Tamanho da fonte dos terminais", width: 230) { _ in
            PopHeader(title: "Fonte do terminal")
            HStack(spacing: 10) {
                Button { settings.fontSize = max(9, settings.fontSize - 1) } label: { Image(systemName: "textformat.size.smaller") }
                Text("\(Int(settings.fontSize)) pt").font(ADLFont.heading(14)).frame(minWidth: 50)
                Button { settings.fontSize = min(28, settings.fontSize + 1) } label: { Image(systemName: "textformat.size.larger") }
                Spacer()
                Button("Padrão") { settings.fontSize = 13 }
            }
            .buttonStyle(ADLButtonStyle(prominent: false))
        }
    }
}
