import Foundation
import Network
import PeepCore
import CoreImage.CIFilterBuiltins
import AppKit
import Combine
import Security

/// Acesso remoto (celular) — DESLIGADO por padrão.
/// Serve uma página simples protegida por token para listar terminais, ler a saída e digitar.
/// Camadas: token secreto no link + (opcional) senha do usuário com limite de tentativas por IP.
/// Na LAN o tráfego é HTTP puro; pelo túnel Cloudflare é HTTPS até a Cloudflare (que termina o TLS).
@MainActor
final class RemoteServer: ObservableObject {
    @Published var running = false
    @Published var urls: [String] = []
    @Published var lastError: String?
    let tunnel = CloudflareTunnel()
    private var listener: NWListener?
    private weak var state: AppState?
    private var port: UInt16 = UInt16(AppSettings.defaultRemotePort)
    private var bag: Set<AnyCancellable> = []

    init(state: AppState) {
        self.state = state
        // Republica quando o túnel muda (a lista de links depende dele)
        tunnel.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
    }

    nonisolated static func token() -> String {
        if let t = Keychain.get(account: "remote.token"), !t.isEmpty { return t }
        let t = RemoteAuth.randomToken()
        Keychain.set(t, account: "remote.token")
        return t
    }

    static func regenerateToken() { Keychain.delete(account: "remote.token"); _ = token(); RemoteAuth.shared.dropSessions() }

    /// Links para o QR: o do túnel (https) vem primeiro quando estiver no ar.
    var allURLs: [String] {
        var out: [String] = []
        if let u = tunnel.publicURL { out.append("\(u)/#\(Self.token())") }
        return out + urls
    }

    func start() {
        guard listener == nil, let state else { return }
        lastError = nil
        do {
            let p = NWEndpoint.Port(rawValue: UInt16(clamping: state.settings.remotePort)) ?? NWEndpoint.Port(rawValue: UInt16(AppSettings.defaultRemotePort))!
            port = p.rawValue
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: p)
            l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            l.stateUpdateHandler = { [weak self] st in
                Task { @MainActor in self?.listenerChanged(st) }
            }
            l.start(queue: .global(qos: .userInitiated))
            listener = l
            let t = Self.token()
            urls = Self.localAddresses().map { "http://\($0):\(p.rawValue)/#\(t)" }
        } catch { fail(error) }
    }

    private func listenerChanged(_ st: NWListener.State) {
        switch st {
        case .ready: running = true
        case .failed(let e): fail(e); listener?.cancel(); listener = nil; running = false; urls = []
        case .cancelled: running = false
        default: break
        }
    }

    /// Porta fixa: se estiver ocupada, avisa em vez de trocar (o túnel nomeado depende dela).
    private func fail(_ error: Error) {
        if case .posix(let code) = error as? NWError, code == .EADDRINUSE {
            lastError = "A porta \(port) está ocupada por outro programa. Libere-a ou escolha outra porta (no túnel nomeado, a mesma do painel da Cloudflare)."
        } else {
            lastError = "Acesso remoto: \(error.localizedDescription)"
        }
        state?.flash(lastError ?? "")
    }

    func stop() {
        tunnel.stop()
        listener?.cancel(); listener = nil
        running = false; urls = []
        RemoteAuth.shared.dropSessions()
    }

    // MARK: Túnel

    func startTunnel() {
        guard RemoteAuth.shared.hasPassword else {
            state?.flash("Defina a senha de acesso antes de ligar o túnel"); return
        }
        if listener == nil {
            state?.settings.remoteEnabled = true
            start()
        }
        guard listener != nil else { return }
        tunnel.start(port: Int(port))
    }

    func stopTunnel() { tunnel.stop() }

    static func localAddresses() -> [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let f = ptr.pointee
            guard f.ifa_addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: f.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(f.ifa_addr, socklen_t(f.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            out.append(String(cString: host))
        }
        return out
    }

    static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: img)
        let ns = NSImage(size: rep.size); ns.addRepresentation(rep); return ns
    }

    // MARK: HTTP mínimo
    nonisolated private func handle(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .userInitiated))
        receive(conn, acc: Data())
    }

    /// Lê até ter cabeçalho completo e o corpo do tamanho de Content-Length (teto de 64 KB).
    nonisolated private func receive(_ conn: NWConnection, acc: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { conn.cancel(); return }
            var buf = acc
            if let data { buf.append(data) }
            guard buf.count <= 65536 else { conn.cancel(); return }
            if let sep = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<sep.lowerBound], as: UTF8.self)
                let len = head.components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "") } ?? 0
                if buf.count - sep.upperBound >= len || done || err != nil {
                    self.respond(to: String(decoding: buf, as: UTF8.self), on: conn); return
                }
            } else if done || err != nil { conn.cancel(); return }
            self.receive(conn, acc: buf)
        }
    }

    nonisolated private func send(_ conn: NWConnection, status: String = "200 OK", type: String, body: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n"
            + "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8); out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }

    nonisolated private func json(_ conn: NWConnection, _ obj: Any, status: String = "200 OK") {
        let d = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        send(conn, status: status, type: "application/json; charset=utf-8", body: d)
    }

    /// Conexão vinda da própria máquina (é assim que o cloudflared entrega os pedidos do túnel).
    nonisolated private static func isLoopback(_ ep: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = ep else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || a.asIPv4?.isLoopback == true
        case .name(let n, _): return n == "localhost"
        @unknown default: return false
        }
    }

    nonisolated private static func hostString(_ ep: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = ep else { return "?" }
        return "\(host)".components(separatedBy: "%").first ?? "?"
    }

    nonisolated private func respond(to raw: String, on conn: NWConnection) {
        let parts = raw.components(separatedBy: "\r\n\r\n")
        let lines = parts[0].components(separatedBy: "\r\n")
        let reqLine = lines.first?.split(separator: " ").map(String.init) ?? []
        guard reqLine.count >= 2 else { conn.cancel(); return }
        let method = reqLine[0]
        let comps = URLComponents(string: "http://x" + reqLine[1])
        let path = comps?.path ?? "/"
        let body = parts.dropFirst().joined(separator: "\r\n\r\n")
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            let kv = l.split(separator: ":", maxSplits: 1)
            if kv.count == 2 { headers[kv[0].lowercased().trimmingCharacters(in: .whitespaces)] = kv[1].trimmingCharacters(in: .whitespaces) }
        }

        if path == "/" {
            send(conn, type: "text/html; charset=utf-8", body: Data(Self.page.utf8)); return
        }
        // Ícones da marca (públicos: não revelam nada): favicon, tela de início do iPhone e PWA.
        let icons: [String: (String, String, String)] = [
            "/favicon.ico": ("favicon", "ico", "image/x-icon"),
            "/apple-touch-icon.png": ("apple-touch-icon", "png", "image/png"),
            "/icon-192.png": ("pwa-icon-192", "png", "image/png"),
            "/icon-512.png": ("pwa-icon-512", "png", "image/png"),
        ]
        if let i = icons[path], let url = Brand.url(i.0, i.1), let data = try? Data(contentsOf: url) {
            send(conn, type: i.2, body: data); return
        }
        if path == "/manifest.webmanifest" {
            let m = ##"{"name":"Peep Terminal","short_name":"Peep","display":"standalone","background_color":"#0B1F3B","theme_color":"#0B1F3B","icons":[{"src":"/icon-192.png","sizes":"192x192","type":"image/png"},{"src":"/icon-512.png","sizes":"512x512","type":"image/png"}]}"##
            send(conn, type: "application/manifest+json", body: Data(m.utf8)); return
        }

        // IP do cliente: o cabeçalho da Cloudflare só vale se o pedido veio do cloudflared local
        let loop = Self.isLoopback(conn.endpoint)
        let viaTunnel = loop && (headers["cf-connecting-ip"] != nil || headers["cf-ray"] != nil)
        let ip = (loop ? headers["cf-connecting-ip"] : nil) ?? Self.hostString(conn.endpoint)
        let auth = RemoteAuth.shared

        let wait = auth.blockedFor(ip)
        if wait > 0 {
            json(conn, ["error": "Muitas tentativas. Tente de novo em \(max(1, wait / 60)) min.", "retry": wait], status: "429 Too Many Requests"); return
        }
        // 1ª camada: token (Authorization: Bearer ...), comparação em tempo constante
        let bearer = headers["authorization"]?.split(separator: " ").last.map(String.init) ?? ""
        guard RemoteAuth.constantTimeEqual(Array(bearer.utf8), Array(Self.token().utf8)) else {
            auth.recordFailure(ip)
            json(conn, ["error": "Link inválido (token)"], status: "401 Unauthorized"); return
        }
        // 2ª camada: senha. Pelo túnel ela é obrigatória, mesmo que alguém a remova com o túnel no ar.
        if auth.hasPassword {
            if method == "POST", path == "/api/login" {
                let o = body.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                switch auth.login((o?["password"] as? String) ?? "", ip: ip) {
                case .ok(let s): json(conn, ["session": s])
                case .wrong: json(conn, ["need": "password", "error": "Senha incorreta"], status: "401 Unauthorized")
                case .blocked(let w): json(conn, ["error": "Muitas tentativas. Tente de novo em \(max(1, w / 60)) min.", "retry": w], status: "429 Too Many Requests")
                case .noPassword: json(conn, ["session": ""])
                }
                return
            }
            guard auth.validSession(headers["x-peep-session"] ?? "") else {
                json(conn, ["need": "password"], status: "401 Unauthorized"); return
            }
        } else if viaTunnel {
            json(conn, ["error": "Acesso pelo túnel exige senha. Defina-a no Mac."], status: "403 Forbidden"); return
        } else if path == "/api/login" {
            json(conn, ["session": ""]); return
        }

        Task { @MainActor [weak self] in
            guard let self, let state = self.state else { conn.cancel(); return }
            switch (method, path) {
            case ("GET", "/api/list"):
                let r = await state.handle(PeepRequest(cmd: .list))
                self.json(conn, (r.terminals ?? []).map { ["id": $0.id, "title": $0.title, "workspace": $0.workspace] })
            case ("GET", "/api/read"):
                let q = comps?.queryItems ?? []
                let id = q.first { $0.name == "id" }?.value ?? ""
                let n = Int(q.first { $0.name == "n" }?.value ?? "80") ?? 80
                let r = await state.handle(PeepRequest(cmd: .read, target: id, lines: n))
                self.json(conn, ["output": r.output ?? r.message ?? ""])
            case ("POST", "/api/send"):
                guard let d = body.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let id = o["id"] as? String, let text = o["text"] as? String,
                      let tab = state.resolve(id, from: nil) else { self.json(conn, ["error": "pedido inválido"], status: "400 Bad Request"); return }
                let s = state.session(for: tab)
                if (o["enter"] as? Bool) ?? true { s.submit(text) } else { s.sendRaw(text) }
                self.json(conn, ["ok": true])
            case ("GET", "/api/actions"):
                self.json(conn, state.remoteActionsCatalog())
            case ("POST", "/api/action"):
                guard let d = body.data(using: .utf8),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { self.json(conn, ["error": "pedido inválido"], status: "400 Bad Request"); return }
                let r = state.remoteRunAction(o)
                self.json(conn, ["ok": r.ok, "message": r.message, "id": r.id as Any? ?? NSNull()])
            default:
                self.json(conn, ["error": "não encontrado"], status: "404 Not Found")
            }
        }
    }

    nonisolated private static let page = #"""
    <!doctype html><html lang="pt-BR"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,interactive-widget=resizes-content">
    <meta name="referrer" content="no-referrer"><meta name="apple-mobile-web-app-capable" content="yes"><meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent"><title>Peep Terminal</title>
    <link rel="icon" href="/favicon.ico"><link rel="apple-touch-icon" href="/apple-touch-icon.png">
    <link rel="manifest" href="/manifest.webmanifest"><meta name="theme-color" content="#0B1F3B"><style>
    :root{--bg:#0B1F3B;--bg2:#08172C;--panel:#12305A;--panel2:#173A6B;--line:#23406A;--txt:#F4F1EA;--dim:#93A6C2;--gold:#C9A961;--cta:#C4604F;--ok:#5FBF8F;--warn:#E0B04C;--bad:#E26D5C;--term:#06112A}
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    html,body{height:100%}
    body{margin:0;display:flex;flex-direction:column;height:100dvh;background:radial-gradient(120% 60% at 50% -10%,#14305A 0%,var(--bg) 60%);color:var(--txt);font:15px/1.45 -apple-system,BlinkMacSystemFont,Inter,sans-serif;-webkit-text-size-adjust:100%;overscroll-behavior:none}
    button{font:inherit;color:inherit;cursor:pointer;border:0;background:none;padding:0}
    header{display:flex;align-items:center;gap:10px;padding:calc(env(safe-area-inset-top) + 10px) 14px 8px}
    header img{width:32px;height:32px;border-radius:9px;box-shadow:0 0 0 1px rgba(255,255,255,.08)}
    .brand{flex:1;min-width:0;display:flex;flex-direction:column;line-height:1.15}
    .brand b{font-size:16px;letter-spacing:.2px;color:var(--gold)}
    .stat{display:flex;align-items:center;gap:6px;font-size:12px;color:var(--dim)}
    .dot{width:8px;height:8px;border-radius:50%;background:var(--warn);box-shadow:0 0 0 3px rgba(224,176,76,.15);transition:background .2s}
    .dot.ok{background:var(--ok);box-shadow:0 0 0 3px rgba(95,191,143,.15)}.dot.bad{background:var(--bad);box-shadow:0 0 0 3px rgba(226,109,92,.18)}
    .ib{width:40px;height:40px;border-radius:12px;background:var(--panel);border:1px solid var(--line);display:grid;place-items:center;transition:transform .12s,background .12s}
    .ib:active{transform:scale(.94);background:var(--panel2)}.ib svg{width:20px;height:20px;stroke:var(--txt);fill:none;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
    .ib.spin svg{animation:sp .7s linear}@keyframes sp{to{transform:rotate(360deg)}}
    #tabs{display:flex;gap:8px;overflow-x:auto;padding:2px 14px 10px;scrollbar-width:none;-webkit-overflow-scrolling:touch}#tabs::-webkit-scrollbar{display:none}
    .tab{flex:none;max-width:70vw;padding:8px 14px;border-radius:999px;background:var(--panel);border:1px solid var(--line);color:var(--dim);font-size:14px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;transition:background .15s,color .15s,border-color .15s}
    .tab.on{background:var(--gold);border-color:var(--gold);color:#1B1608;font-weight:600}
    .empty{color:var(--dim);font-size:13px;padding:8px 2px}
    main{flex:1;min-height:0;display:flex;flex-direction:column;padding:0 12px calc(env(safe-area-inset-bottom) + 10px);gap:8px}
    #scr{position:relative;flex:1;min-height:0}
    pre{margin:0;position:absolute;inset:0;overflow:auto;background:var(--term);border:1px solid var(--line);border-radius:16px;padding:12px;color:#E8EEF7;white-space:pre;font:12px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;-webkit-overflow-scrolling:touch;overscroll-behavior:contain;box-shadow:inset 0 1px 0 rgba(255,255,255,.03),0 8px 24px rgba(0,0,0,.25)}
    #jb{position:absolute;right:12px;bottom:12px;width:40px;height:40px;border-radius:50%;background:var(--gold);color:#1B1608;display:grid;place-items:center;box-shadow:0 6px 16px rgba(0,0,0,.4)}
    #jb[hidden]{display:none}#jb svg{width:20px;height:20px;stroke:#1B1608;fill:none;stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round}
    #keys{display:flex;gap:6px;overflow-x:auto;scrollbar-width:none;-webkit-overflow-scrolling:touch}#keys::-webkit-scrollbar{display:none}
    .k{flex:none;min-width:44px;height:38px;padding:0 12px;border-radius:10px;background:var(--panel);border:1px solid var(--line);font-size:14px;font-weight:500;transition:transform .1s,background .1s}
    .k:active{transform:scale(.95);background:var(--panel2)}.k.cta{background:var(--cta);border-color:transparent}.k.danger{color:#FFB3A8;border-color:rgba(226,109,92,.45)}
    .sep{flex:none;width:1px;background:var(--line);margin:4px 2px}
    form{display:flex;gap:8px}
    #x{flex:1;min-width:0;height:48px;padding:0 16px;border-radius:24px;border:1px solid var(--line);background:var(--bg2);color:var(--txt);font:16px -apple-system,Inter,sans-serif;outline:none;transition:border-color .15s}
    #x:focus{border-color:var(--gold)}#x::placeholder{color:#6F84A3}
    #sb{flex:none;width:48px;height:48px;border-radius:50%;background:var(--cta);display:grid;place-items:center;transition:transform .1s}
    #sb:active{transform:scale(.93)}#sb svg{width:22px;height:22px;stroke:#fff;fill:none;stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round}
    #lg{display:none;margin:auto;width:100%;max-width:380px;padding:24px 20px;text-align:center}
    #lg img{width:64px;height:64px;border-radius:16px;margin-bottom:14px}#lg h2{margin:0 0 6px;font-size:20px;color:var(--gold)}
    #lg p{margin:0 0 18px;color:var(--dim);font-size:14px}
    #lg input{width:100%;height:50px;padding:0 16px;border-radius:14px;border:1px solid var(--line);background:var(--bg2);color:var(--txt);font:16px -apple-system,Inter,sans-serif;outline:none;text-align:center}
    #lg input:focus{border-color:var(--gold)}
    #lg .go{width:100%;height:50px;margin-top:10px;border-radius:14px;background:var(--cta);font-weight:600}
    #le{min-height:20px;margin:12px 0 0;color:var(--bad);font-size:13px}
    body.login #mn,body.login #tabs,body.login .ib{display:none}body.login #lg{display:block}

    #bd{position:fixed;inset:0;background:rgba(3,10,24,.6);opacity:0;pointer-events:none;transition:opacity .2s;z-index:20}#bd.on{opacity:1;pointer-events:auto}
    #sh{position:fixed;left:0;right:0;bottom:0;max-height:82dvh;display:flex;flex-direction:column;background:#0E264A;border:1px solid var(--line);border-bottom:0;border-radius:22px 22px 0 0;transform:translateY(105%);transition:transform .25s cubic-bezier(.2,.8,.2,1);z-index:21;padding-bottom:env(safe-area-inset-bottom)}
    #sh.on{transform:none}
    .grab{width:40px;height:4px;border-radius:2px;background:var(--line);margin:8px auto 0}
    .sh-h{display:flex;align-items:center;gap:10px;padding:10px 16px 6px}.sh-h h3{margin:0;flex:1;font-size:17px;color:var(--gold)}
    .sh-h small{display:block;color:var(--dim);font-size:12px;font-weight:400}
    .seg{display:flex;gap:6px;padding:4px 14px 10px}.seg button{flex:1;height:36px;border-radius:10px;background:var(--panel);border:1px solid var(--line);color:var(--dim);font-size:14px;font-weight:500}
    .seg button.on{background:var(--gold);border-color:var(--gold);color:#1B1608;font-weight:600}
    #body{overflow:auto;padding:0 14px 16px;-webkit-overflow-scrolling:touch;overscroll-behavior:contain}
    .card{background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:12px;margin-bottom:10px}
    .card h4{margin:0;font-size:15px;display:flex;gap:8px;align-items:center}.card p{margin:2px 0 0;color:var(--dim);font-size:12.5px}
    .card code{display:block;margin-top:8px;padding:8px 10px;background:var(--term);border:1px solid var(--line);border-radius:10px;font:11.5px/1.4 ui-monospace,Menlo,monospace;color:#E8EEF7;white-space:pre-wrap;word-break:break-all}
    .card .v{color:var(--gold)}
    .acts{display:flex;flex-wrap:wrap;gap:8px;margin-top:10px}.acts button{height:38px;padding:0 14px;border-radius:10px;background:var(--panel2);border:1px solid var(--line);font-size:14px;font-weight:500}
    .acts button.cta{background:var(--cta);border-color:transparent}.acts button:disabled{opacity:.4}
    .big{display:flex;flex-direction:column;align-items:flex-start;width:100%;text-align:left;padding:14px;border-radius:14px;background:var(--panel);border:1px solid var(--line);margin-bottom:10px}
    .big b{font-size:15px}.big span{color:var(--dim);font-size:12.5px;margin-top:2px}.big:active{background:var(--panel2)}
    .fld{margin-top:10px}.fld label{display:block;font-size:12px;color:var(--dim);margin-bottom:4px}
    .fld input,#q{width:100%;height:42px;padding:0 12px;border-radius:12px;border:1px solid var(--line);background:var(--bg2);color:var(--txt);font:16px -apple-system,Inter,sans-serif;outline:none}
    .fld input:focus,#q:focus{border-color:var(--gold)}#q{margin-bottom:10px}
    .tag{display:inline-block;font-size:11px;padding:2px 8px;border-radius:999px;background:rgba(201,169,97,.15);color:var(--gold);margin:6px 6px 0 0}
    .note{color:var(--dim);font-size:12.5px;padding:2px 2px 12px}
    #toast{position:fixed;left:50%;top:calc(env(safe-area-inset-top) + 14px);transform:translate(-50%,-140%);max-width:90vw;padding:10px 16px;border-radius:14px;background:#0B2A22;border:1px solid rgba(95,191,143,.5);color:#BFF0D8;font-size:14px;z-index:30;transition:transform .3s cubic-bezier(.2,.8,.2,1);box-shadow:0 10px 24px rgba(0,0,0,.4)}
    #toast.bad{background:#34130F;border-color:rgba(226,109,92,.6);color:#FFC8BF}#toast.on{transform:translate(-50%,0)}
    body.login #sh,body.login #bd{display:none}
    @media (prefers-reduced-motion:reduce){*{transition:none!important;animation:none!important}}
    </style></head><body>
    <header><img src="/icon-192.png" alt="">
    <div class="brand"><b>Peep Terminal</b><span class="stat"><i class="dot" id="dot"></i><span id="stt">conectando…</span></span></div>
    <button class="ib" id="ac" aria-label="Ações"><svg viewBox="0 0 24 24"><rect x="3.5" y="3.5" width="7" height="7" rx="2"/><rect x="13.5" y="3.5" width="7" height="7" rx="2"/><rect x="3.5" y="13.5" width="7" height="7" rx="2"/><rect x="13.5" y="13.5" width="7" height="7" rx="2"/></svg></button>
    <button class="ib" id="rf" aria-label="Atualizar"><svg viewBox="0 0 24 24"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg></button></header>
    <nav id="tabs" aria-label="Terminais"></nav>
    <section id="lg"><img src="/icon-192.png" alt=""><h2>Acesso protegido</h2><p>Digite a senha definida no Mac.</p>
    <input id="pw" type="password" placeholder="Senha de acesso" autocomplete="current-password"><button class="go" id="go">Entrar</button><p id="le"></p></section>
    <main id="mn">
    <div id="scr"><pre id="o" tabindex="0">Conectando…</pre><button id="jb" aria-label="Ir para o fim" hidden><svg viewBox="0 0 24 24"><path d="M12 5v14M5 12l7 7 7-7"/></svg></button></div>
    <div id="keys">
    <button class="k" data-k="esc">Esc</button><button class="k" data-k="tab">Tab</button><button class="k" data-k="stab">⇧Tab</button>
    <button class="k" data-k="up">↑</button><button class="k" data-k="down">↓</button><button class="k" data-k="left">←</button><button class="k" data-k="right">→</button>
    <i class="sep"></i><button class="k" data-k="1">1</button><button class="k" data-k="2">2</button><button class="k" data-k="3">3</button><button class="k" data-k="y">y</button><button class="k" data-k="n">n</button>
    <i class="sep"></i><button class="k danger" data-k="ctrlc">Ctrl+C</button><button class="k cta" data-k="enter">Enter ↵</button></div>
    <form id="f" autocomplete="off"><input id="x" placeholder="Digite e envie ao terminal" autocapitalize="off" autocorrect="off" spellcheck="false" enterkeyhint="send" aria-label="Texto para o terminal">
    <button id="sb" type="submit" aria-label="Enviar"><svg viewBox="0 0 24 24"><path d="M12 19V5M5 12l7-7 7 7"/></svg></button></form>
    </main>
    <div id="bd"></div><div id="toast" role="status"></div>
    <aside id="sh" aria-hidden="true"><div class="grab"></div>
    <div class="sh-h"><h3>Ações<small id="dst"></small></h3><button class="ib" id="cl" aria-label="Fechar"><svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg></button></div>
    <div class="seg" id="seg"><button data-p="tmux" class="on">tmux</button><button data-p="cred">Credenciais</button><button data-p="snip">Snippets</button></div>
    <div id="body"></div></aside>
    <script>
    const $=id=>document.getElementById(id);
    const tok=location.hash.slice(1);let ses=sessionStorage.getItem('peep.s')||'',cur=sessionStorage.getItem('peep.t')||'',last='',lastOk=0,stick=true,busy=false;
    const H=()=>({Authorization:'Bearer '+tok,'X-Peep-Session':ses});
    const KEYS={esc:'\x1b',tab:'\t',stab:'\x1b[Z',up:'\x1b[A',down:'\x1b[B',right:'\x1b[C',left:'\x1b[D',ctrlc:'\x03',enter:'\r'};
    function status(kind,msg){$('dot').className='dot'+(kind?' '+kind:'');$('stt').textContent=msg}
    function showLogin(m){document.body.className='login';$('le').textContent=m||'';$('pw').focus()}
    async function api(p,o={}){o.headers=H();const r=await fetch(p,o);
      if(r.status==401||r.status==429||r.status==403){const j=await r.json().catch(()=>({}));
        if(j.need=='password'){showLogin(j.error);throw 0}
        if(document.body.className=='login'){$('le').textContent=j.error||'Não autorizado'}else{status('bad',j.error||'Não autorizado')}throw 0}
      return r}
    async function login(){$('le').textContent='';const r=await fetch('/api/login',{method:'POST',headers:H(),body:JSON.stringify({password:$('pw').value})});
      const j=await r.json().catch(()=>({}));
      if(r.ok){ses=j.session||'';sessionStorage.setItem('peep.s',ses);$('pw').value='';document.body.className='';ls()}else $('le').textContent=j.error||'Senha incorreta'}
    $('go').onclick=login;$('pw').onkeydown=e=>{if(e.key=='Enter')login()};
    function drawTabs(a){tabsCache=a;const box=$('tabs');box.replaceChildren();
      if(!a.length){const d=document.createElement('div');d.className='empty';d.textContent='Nenhum terminal aberto no Mac.';box.append(d);return}
      for(const x of a){const b=document.createElement('button');b.className='tab'+(x.id==cur?' on':'');b.textContent=x.title;b.title=x.workspace;b.setAttribute('role','tab');
        b.onclick=()=>{cur=x.id;sessionStorage.setItem('peep.t',cur);last='';drawTabs(a);stick=true;rd();b.scrollIntoView({inline:'center',block:'nearest',behavior:'smooth'})};box.append(b)}
      const on=box.querySelector('.on');if(on)on.scrollIntoView({inline:'center',block:'nearest'})}
    async function ls(){try{const a=await(await api('/api/list')).json();
      if(!a.some(x=>x.id==cur))cur=a.length?a[0].id:'';sessionStorage.setItem('peep.t',cur);drawTabs(a);rd()}catch(e){status('bad','sem conexão')}}
    function fit(txt){const o=$('o');let cols=20;for(const l of txt.split('\n'))if(l.length>cols)cols=l.length;cols=Math.min(cols,200);
      const w=o.clientWidth-26;const fs=Math.max(6.8,Math.min(13,w/(cols*0.602)));o.style.fontSize=fs.toFixed(2)+'px'}
    function clean(s){return s.replace(/\x1b\[[0-9;?]*[ -\/]*[@-~]/g,'').replace(/[ \t]+$/gm,'').replace(/^\n+/,'')}
    async function rd(){if(!cur||document.body.className=='login'||busy)return;busy=true;
      try{const r=await api('/api/read?id='+encodeURIComponent(cur)+'&n=120');const t=clean((await r.json()).output||'');
        lastOk=Date.now();if(t!==last){last=t;const o=$('o');o.textContent=t||'(sem saída)';fit(t);if(stick)o.scrollTop=o.scrollHeight}tick()}
      catch(e){if(e!==0)status('bad','sem conexão')}finally{busy=false}}
    function tick(){if(!lastOk)return;const s=Math.round((Date.now()-lastOk)/1000);
      if(s<8)status('ok',s<3?'ao vivo':'há '+s+' s');else status('',  'há '+s+' s')}
    $('o').addEventListener('scroll',()=>{const o=$('o');stick=o.scrollTop+o.clientHeight>=o.scrollHeight-40;$('jb').hidden=stick},{passive:true});
    $('jb').onclick=()=>{const o=$('o');stick=true;o.scrollTo({top:o.scrollHeight,behavior:'smooth'});$('jb').hidden=true};
    async function send(text,enter){if(!cur)return;try{await api('/api/send',{method:'POST',body:JSON.stringify({id:cur,text,enter})});stick=true;setTimeout(rd,350);setTimeout(rd,1200)}catch(e){}}
    $('keys').addEventListener('click',e=>{const b=e.target.closest('.k');if(!b)return;if(navigator.vibrate)navigator.vibrate(8);
      const k=b.dataset.k;send(k in KEYS?KEYS[k]:k,false)});
    $('f').addEventListener('submit',e=>{e.preventDefault();const x=$('x'),v=x.value;if(v){send(v,true);x.value=''}else send('\r',false);x.focus()});
    $('rf').onclick=()=>{const b=$('rf');b.classList.remove('spin');void b.offsetWidth;b.classList.add('spin');ls()};
    addEventListener('resize',()=>fit(last));
    document.addEventListener('visibilitychange',()=>{if(!document.hidden)rd()});
    setInterval(()=>{if(!document.hidden)rd()},2500);setInterval(()=>{if(!document.hidden)ls()},15000);setInterval(tick,1000);

    /* ===== Ações: tmux, credenciais e snippets (mesmo efeito dos botões do app, no terminal escolhido aqui) ===== */
    let cat=null,pane='tmux',open_=null,toastT=0,tabsCache=[];
    const el=(t,c,x)=>{const e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e};
    function toast(m,bad){const t=$('toast');t.textContent=m;t.className=(bad?'bad ':'')+'on';clearTimeout(toastT);toastT=setTimeout(()=>t.className=bad?'bad':'',3200)}
    function sheet(on){$('sh').classList.toggle('on',on);$('bd').classList.toggle('on',on);$('sh').setAttribute('aria-hidden',!on)}
    function destLabel(){const t=tabsCache.find(x=>x.id==cur);$('dst').textContent=t?'Enviar para: '+t.title:'Nenhum terminal selecionado'}
    async function loadActs(){$('body').replaceChildren(el('div','note','Carregando…'));
      try{cat=await(await api('/api/actions')).json();draw()}catch(e){$('body').replaceChildren(el('div','note','Não consegui carregar as ações.'))}}
    async function run(o,keep){try{const r=await api('/api/action',{method:'POST',body:JSON.stringify(Object.assign({id:cur},o))});const j=await r.json();
      toast(j.message||(j.ok?'Feito':'Não foi possível'),!j.ok);if(navigator.vibrate)navigator.vibrate(j.ok?10:[20,40,20]);
      if(j.ok&&!keep)sheet(false);
      if(j.id){cur=j.id;sessionStorage.setItem('peep.t',cur);last='';stick=true;setTimeout(ls,500)}else{stick=true;setTimeout(rd,350)}}catch(e){toast('Sem conexão',true)}}
    function drawTmux(b){const t=cat.tmux;if(!t.installed)b.append(el('div','note','O tmux não está instalado no Mac.'));
      for(const a of t.actions){const x=el('button','big');x.append(el('b','',a.label),el('span','',a.hint));
        if(a.key!='clear'&&!t.installed)x.disabled=true;x.onclick=()=>run({type:'tmux',name:a.key});b.append(x)}}
    function drawCred(b){b.append(el('div','note','A senha não vem para o celular: ela é colada no terminal, no Mac. Nada leva Enter, então você confere e confirma.'));
      if(!cat.credentials.length)b.append(el('div','note','Nenhuma credencial salva no app.'));
      for(const c of cat.credentials){const d=el('div','card');const h4=el('h4','',c.title);d.append(h4,el('p','',c.kind+(c.host?' · '+c.host:'')+(c.user?' · '+c.user:'')));
        if(c.connect)d.append(el('code','',c.connect));
        const ac=el('div','acts');
        if(c.canConnect){const k=el('button','cta','Conectar');k.onclick=()=>run({type:'cred',op:'connect',cred:c.id});ac.append(k)}
        const p=el('button','','Colar senha');p.disabled=!c.hasSecret;p.onclick=()=>run({type:'cred',op:'password',cred:c.id});ac.append(p);
        const x=el('button','','Injetar contexto');x.onclick=()=>run({type:'cred',op:'context',cred:c.id});ac.append(x);d.append(ac);b.append(d)}}
    function drawSnip(b){const q=el('input');q.id='q';q.placeholder='Buscar snippet';q.setAttribute('autocapitalize','off');q.value=drawSnip.q||'';b.append(q);const box=el('div');b.append(box);
      const paint=()=>{drawSnip.q=q.value;const s=q.value.toLowerCase();box.replaceChildren();
        const list=cat.snippets.filter(x=>!s||(x.title+' '+x.tags.join(' ')+' '+x.body).toLowerCase().includes(s));
        if(!list.length)box.append(el('div','note','Nenhum snippet encontrado.'));
        for(const sn of list.slice(0,60)){const d=el('div','card');const h=el('h4','',(sn.emoji?sn.emoji+' ':'')+sn.title);d.append(h);
          if(sn.note)d.append(el('p','',sn.note));
          if(sn.tags.length){const w=el('div');for(const t of sn.tags)w.append(el('span','tag',t));d.append(w)}
          d.firstChild.style.cursor='pointer';
          const body=el('div');body.hidden=open_!=sn.id;
          const code=el('code');code.append(...hl(sn.body));body.append(code);const vals={};
          for(const v of sn.vars){const f=el('div','fld');f.append(el('label','',v.name));const i=el('input');i.placeholder=v.fallback||'';i.setAttribute('autocapitalize','off');i.setAttribute('autocorrect','off');i.oninput=()=>vals[v.name]=i.value;f.append(i);body.append(f)}
          const ac=el('div','acts');const a1=el('button','','Colar');a1.onclick=()=>run({type:'snippet',snippet:sn.id,values:vals,enter:false});
          const a2=el('button','cta','Executar');a2.onclick=()=>run({type:'snippet',snippet:sn.id,values:vals,enter:true});ac.append(a1,a2);body.append(ac);d.append(body);
          h.onclick=()=>{open_=open_==sn.id?null:sn.id;body.hidden=open_!=sn.id};box.append(d)}};
      q.oninput=paint;paint()}
    function hl(s){const out=[];let i=0;const re=/\{\{\s*([A-Za-z0-9_\-]+)\s*(?::([^}]*))?\}\}/g;let m;
      while((m=re.exec(s))){if(m.index>i)out.push(document.createTextNode(s.slice(i,m.index)));out.push(el('span','v',m[0]));i=m.index+m[0].length}
      if(i<s.length)out.push(document.createTextNode(s.slice(i)));return out}
    function draw(){destLabel();const b=$('body');b.replaceChildren();for(const x of $('seg').children)x.classList.toggle('on',x.dataset.p==pane);
      ({tmux:drawTmux,cred:drawCred,snip:drawSnip})[pane](b)}
    $('seg').onclick=e=>{const p=e.target.dataset&&e.target.dataset.p;if(!p)return;pane=p;if(cat)draw();else loadActs()};
    $('ac').onclick=()=>{open_=null;sheet(true);loadActs()};$('cl').onclick=()=>sheet(false);$('bd').onclick=()=>sheet(false);
    if(!tok)status('bad','link sem token');else ls();
    </script></body></html>
    """#
}
