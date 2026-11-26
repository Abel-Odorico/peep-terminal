import AppKit
import WebKit
import PeepCore

/// Portais: um agente dirige o navegador conectado (`peep portal <ação> …`).
/// Contrato com o AppState: recebe a ação e os argumentos já separados e devolve a resposta pronta.
@MainActor
enum Portal {
    static let actions = ["navigate", "snapshot", "click", "fill", "type", "key", "scroll",
                          "wait", "text", "html", "screenshot", "info"]

    /// Último campo preenchido por aba: alvo do `type`/`key` quando nada está focado.
    private static var lastFilled: [UUID: String] = [:]

    static func run(_ action: String, _ args: [String], on web: WebSession) async -> PeepResponse {
        switch action {
        case "navigate":
            guard !args.isEmpty else { return .fail(.badRequest, "uso: peep portal navigate <url>") }
            let url = normalize(args.joined(separator: " "))
            // Só web: file:// leria arquivos locais fora das regras da CLI do agente.
            let scheme = URL(string: url)?.scheme?.lowercased()
            guard scheme == "http" || scheme == "https" || url == "about:blank" else {
                return .fail(.badRequest, "o portal só abre http(s): \(url)")
            }
            switch await web.loadAndWait(url, timeout: 15) {
            case .finished: return ok(header(web))
            case .timedOut: return ok(header(web) + "\n(ainda carregando após 15 s)")
            case .failed(let why): return .fail(.failed, "falha ao abrir \(url): \(why)")
            }

        case "snapshot":
            return await js(["op": "snapshot"], web, prefix: header(web) + "\n")

        case "click":
            guard let r = ref(args.first) else { return .fail(.badRequest, "uso: peep portal click @eN") }
            let res = await js(["op": "click", "ref": r], web)
            guard res.ok else { return res }
            try? await Task.sleep(nanoseconds: 400_000_000)     // deixa a página reagir antes de relatar a URL
            return ok((res.output ?? "") + "\nurl: \(web.webView.url?.absoluteString ?? "")")

        case "fill":
            guard let r = ref(args.first), args.count >= 2 else { return .fail(.badRequest, "uso: peep portal fill @eN \"texto\"") }
            let res = await js(["op": "fill", "ref": r, "value": args.dropFirst().joined(separator: " ")], web)
            if res.ok { lastFilled[web.tabID] = r }
            return res

        case "type":
            let text = args.joined(separator: " ")
            guard !text.isEmpty else { return .fail(.badRequest, "uso: peep portal type \"texto\"") }
            return await js(["op": "type", "value": text, "last": lastFilled[web.tabID] ?? ""], web)

        case "key":
            guard let k = key(args.first) else {
                return .fail(.badRequest, "uso: peep portal key Enter|Tab|Escape|ArrowUp|ArrowDown|ArrowLeft|ArrowRight|Backspace")
            }
            return await js(["op": "key", "key": k, "last": lastFilled[web.tabID] ?? ""], web)

        case "scroll":
            let first = args.first?.lowercased() ?? "down"
            if let r = ref(first) { return await js(["op": "scroll", "ref": r], web) }
            let sign: Int
            switch first {
            case "down", "baixo": sign = 1
            case "up", "cima": sign = -1
            default: return .fail(.badRequest, "uso: peep portal scroll down|up [px] ou scroll @eN")
            }
            guard let px = args.count > 1 ? Int(args[1]) : 400, px > 0 else { return .fail(.badRequest, "px deve ser um número positivo") }
            return await js(["op": "scroll", "dy": sign * min(px, 20_000)], web)

        case "wait":
            if let r = ref(args.first) {
                let ms = min(max(args.count > 1 ? Int(args[1]) ?? 5000 : 5000, 0), 30_000)
                return await js(["op": "wait", "ref": r, "ms": ms], web, timeout: Double(ms) / 1000 + 5)
            }
            guard let s = args.first, let ms = Int(s), ms >= 0 else { return .fail(.badRequest, "uso: peep portal wait @eN [ms] ou wait <ms>") }
            let n = min(ms, 30_000)
            try? await Task.sleep(nanoseconds: UInt64(n) * 1_000_000)
            return ok("esperou \(n) ms" + (ms > n ? " (máximo de 30000)" : ""))

        case "text", "html":
            var a: [String: Any] = ["op": action]
            if let s = args.first {
                guard let r = ref(s) else { return .fail(.badRequest, "uso: peep portal \(action) [@eN]") }
                a["ref"] = r
            }
            let res = await js(a, web)
            guard res.ok else { return res }
            return ok(cap(res.output ?? "", bytes: action == "text" ? 20_000 : 50_000))

        case "screenshot":
            return await screenshot(web)

        case "info":
            let v = web.webView
            return ok("""
            url: \(v.url?.absoluteString ?? "")
            título: \(v.title ?? "")
            carregando: \(v.isLoading ? "sim (\(Int(v.estimatedProgress * 100))%)" : "não")
            podeVoltar: \(v.canGoBack ? "sim" : "não")
            podeAvançar: \(v.canGoForward ? "sim" : "não")
            """)

        default:
            return .fail(.badRequest, "ação desconhecida: \(action). Ações: \(actions.joined(separator: ", "))")
        }
    }

    // MARK: JS

    /// Roda o corpo de `PortalJS` com `a` como único argumento (nada é interpolado no código).
    /// Mundo `.page`: o DOM é o mesmo em qualquer mundo, mas no `.page` os setters nativos, os construtores
    /// de evento e o `defineProperty(keyCode)` são os da própria página, então React/Vue e listeners antigos
    /// enxergam exatamente o que um usuário produziria. Num mundo isolado, propriedades definidas no
    /// evento ficam invisíveis para a página. O custo (a página poderia ver ou alterar nossas funções)
    /// é aceitável: os argumentos vão como dados e o resultado é só texto.
    private static func js(_ a: [String: Any], _ web: WebSession, timeout: TimeInterval = 15, prefix: String = "") async -> PeepResponse {
        let once = Once<Result<Any, Error>?>()
        var timer: Task<Void, Never>?
        let result = await withCheckedContinuation { cont in
            once.cont = cont
            web.webView.callAsyncJavaScript(PortalJS.body, arguments: ["a": a], in: nil, in: .page) { once.resume($0) }
            timer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                once.resume(nil)
            }
        }
        timer?.cancel()   // a resposta chegou: o prazo não fica vivo por até 35 s
        switch result {
        case nil:
            return .fail(.failed, "a página não respondeu em \(Int(timeout)) s")
        case .failure(let error):
            let msg = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            return .fail(.failed, "erro de JavaScript na página: \(msg)")
        case .success(let value):
            guard let d = value as? [String: Any], let isOK = d["ok"] as? Bool else { return .fail(.failed, "resposta inesperada da página") }
            if isOK { return ok(prefix + (d["out"] as? String ?? "")) }
            return .fail(PeepErrorCode(rawValue: d["code"] as? String ?? "") ?? .failed, d["msg"] as? String ?? "falhou")
        }
    }

    // MARK: Screenshot

    private static func screenshot(_ web: WebSession) async -> PeepResponse {
        let v = web.webView
        guard v.window != nil, v.bounds.width >= 1, v.bounds.height >= 1 else {
            return .fail(.failed, "screenshot indisponível: a aba do navegador não está visível. Mostre a aba e tente de novo (snapshot e text funcionam sem ela)")
        }
        let once = Once<NSImage?>()
        let image = await withCheckedContinuation { cont in
            once.cont = cont
            v.takeSnapshot(with: nil) { img, _ in once.resume(img) }
            Task { @MainActor in try? await Task.sleep(nanoseconds: 10_000_000_000); once.resume(nil) }
        }
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return .fail(.failed, "o WebKit não gerou a imagem (aba oculta ou ainda carregando?): tente de novo com a aba visível")
        }
        let fm = FileManager.default
        let dir = PeepPaths.supportDirectory.appendingPathComponent("portal", isDirectory: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; f.locale = Locale(identifier: "en_US_POSIX")
        let file = dir.appendingPathComponent("shot-\(f.string(from: Date())).png")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try png.write(to: file, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { return .fail(.failed, "não consegui salvar o screenshot: \(error.localizedDescription)") }
        return ok(file.path)
    }

    // MARK: Auxiliares

    private static func ok(_ s: String) -> PeepResponse { PeepResponse(ok: true, output: s) }

    private static func header(_ web: WebSession) -> String {
        "título: \(web.webView.title ?? "")\nurl: \(web.webView.url?.absoluteString ?? "")"
    }

    /// "@e12" ou "e12" → "e12". Só aceita esse formato.
    private static func ref(_ s: String?) -> String? {
        guard var s else { return nil }
        if s.hasPrefix("@") { s.removeFirst() }
        guard s.count > 1, s.first == "e", s.dropFirst().allSatisfy(\.isASCII), Int(s.dropFirst()) != nil else { return nil }
        return s
    }

    private static func key(_ s: String?) -> String? {
        let names = ["enter": "Enter", "return": "Enter", "tab": "Tab", "escape": "Escape", "esc": "Escape",
                     "arrowup": "ArrowUp", "up": "ArrowUp", "arrowdown": "ArrowDown", "down": "ArrowDown",
                     "arrowleft": "ArrowLeft", "left": "ArrowLeft", "arrowright": "ArrowRight", "right": "ArrowRight",
                     "backspace": "Backspace"]
        return s.flatMap { names[$0.lowercased()] }
    }

    /// Endereços locais sem esquema vão por http; o resto segue a regra do `WebSession.load`.
    static func normalize(_ input: String) -> String {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("://") || s.hasPrefix("about:") || s.hasPrefix("data:") { return s }  // esquema checado no navigate
        if s.hasPrefix("[::1]") { return "http://" + s }
        let host = s.prefix { !"/:?#".contains($0) }.lowercased()
        let local = host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0"
            || [".test", ".local", ".localhost"].contains { host.hasSuffix($0) }
        return (local ? "http://" : "https://") + s
    }

    /// Corta em `bytes` de UTF-8 sem partir caractere.
    private static func cap(_ s: String, bytes: Int) -> String {
        guard s.utf8.count > bytes else { return s }
        var out = ""; var n = 0
        for ch in s { n += ch.utf8.count; if n > bytes { break }; out.append(ch) }
        return out + "\n… (cortado em \(bytes / 1000) KB)"
    }
}

/// Resolve uma continuation uma única vez (resposta ou timeout, o que vier primeiro).
@MainActor
private final class Once<T> {
    var cont: CheckedContinuation<T, Never>?
    func resume(_ v: T) { cont?.resume(returning: v); cont = nil }
}
