import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Um navegador embutido por aba. Mantém o WKWebView vivo enquanto a aba existir.
final class WebSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let tabID: UUID
    let webView: WKWebView
    private let script: String
    var onNavigate: ((String, String) -> Void)?

    @Published var urlString: String
    @Published var title = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false

    // Portal: espera do fim de uma navegação pedida pelo agente
    enum NavOutcome { case finished, failed(String), timedOut }
    private var navWaiter: CheckedContinuation<NavOutcome, Never>?
    private var navTracked: WKNavigation?
    private var navToken = 0

    init(tab: TabModel) {
        tabID = tab.id
        script = tab.script
        urlString = tab.url
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.allowsAirPlayForMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        load(tab.url)
    }

    func load(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var target = trimmed
        if !trimmed.contains("://") {
            if trimmed.contains(".") && !trimmed.contains(" ") {
                target = "https://" + trimmed
            } else {
                let q = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
                target = "https://duckduckgo.com/?q=" + q
            }
        }
        if let url = URL(string: target) { webView.load(URLRequest(url: url)) }
    }

    func openLocalFile(_ url: URL) {
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func sync() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        urlString = webView.url?.absoluteString ?? urlString
        title = webView.title ?? ""
    }

    // MARK: Delegates
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { sync() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        onNavigate?(urlString, title)
        if !script.isEmpty { webView.evaluateJavaScript(script, completionHandler: nil) }
        navEnded(navigation, nil)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { sync(); navEnded(navigation, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        sync(); navEnded(navigation, error)
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if navWaiter != nil && navTracked == nil { navTracked = navigation }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    // MARK: Vídeo
    func pictureInPicture() {
        let js = """
        (function(){var v=document.querySelector('video'); if(!v){return 'sem vídeo'}
        if(v.webkitSetPresentationMode){v.webkitSetPresentationMode('picture-in-picture');return 'ok'}
        if(v.requestPictureInPicture){v.requestPictureInPicture();return 'ok'} return 'indisponível'})()
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: Portal
    /// Carrega com `load` e espera `didFinish`/`didFail` da navegação que começou depois, até `timeout`.
    @MainActor
    func loadAndWait(_ input: String, timeout: TimeInterval) async -> NavOutcome {
        resolveNav(.failed("substituída por outra navegação"))
        navToken += 1
        let token = navToken, before = webView.url
        return await withCheckedContinuation { cont in
            navWaiter = cont
            load(input)
            Task { @MainActor [weak self] in
                // Sem início em 2 s: endereço inválido, ou navegação na mesma página (só a âncora mudou).
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.navToken == token, self.navWaiter != nil, self.navTracked == nil, !self.webView.isLoading else { return }
                self.sync()
                self.resolveNav(self.webView.url != before ? .finished : .failed("a navegação não começou (endereço inválido?)"))
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, self.navToken == token else { return }
                self.resolveNav(.timedOut)
            }
        }
    }

    private func navEnded(_ navigation: WKNavigation?, _ error: Error?) {
        guard navWaiter != nil, let tracked = navTracked, tracked === navigation else { return }
        resolveNav(error.map { .failed($0.localizedDescription) } ?? .finished)
    }

    private func resolveNav(_ outcome: NavOutcome) {
        guard let w = navWaiter else { return }
        navWaiter = nil; navTracked = nil
        w.resume(returning: outcome)
    }

    func evaluate(_ js: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { cont in
            webView.evaluateJavaScript(js) { result, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: result) }
            }
        }
    }
}

struct WebHost: NSViewRepresentable {
    let session: WebSession
    func makeNSView(context: Context) -> WKWebView { session.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct WebTabView: View {
    @EnvironmentObject var state: AppState
    let tab: TabModel
    var body: some View { WebTabInner(tab: tab, session: state.webSession(for: tab)) }
}

struct WebTabInner: View {
    @EnvironmentObject var state: AppState
    let tab: TabModel
    @ObservedObject var session: WebSession
    @PState private var address = ""
    @PState private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { session.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!session.canGoBack)
                Button { session.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!session.canGoForward)
                Button { if session.isLoading { session.webView.stopLoading() } else { session.webView.reload() } } label: {
                    Image(systemName: session.isLoading ? "xmark" : "arrow.clockwise")
                }
                TextField("Buscar ou digitar endereço", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { session.load(address) }
                    .onChange(of: session.urlString) { _, v in address = v }
                    .onAppear { address = session.urlString }

                Button { bookmark(session) } label: { Image(systemName: "star") }.help("Adicionar aos favoritos")

                Menu {
                    Button("Preencher com IA (AutoFill)") { Task { await autoFill(session) } }
                    credentialsMenu(session)
                    Divider()
                    Button("Picture-in-Picture") { session.pictureInPicture() }
                    Button("Abrir arquivo de vídeo local…") { pickLocalVideo(session) }
                    Button("Transcrever arquivo de áudio/vídeo…") { Task { await transcribeFile() } }
                    Divider()
                    Menu("Abrir esta página em…") {
                        Button("Navegador padrão") { if let u = URL(string: session.urlString) { LinkOpener.openDefault(u) } }
                        ForEach(LinkOpener.browsers()) { b in
                            Button(b.name) { if let u = URL(string: session.urlString) { LinkOpener.open(u, in: b) } }
                        }
                    }
                } label: { Image(systemName: busy ? "hourglass" : "wand.and.stars") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.adlPanel)
            .foregroundColor(.adlText)
            WebHost(session: session)
        }
        .onAppear {
            session.onNavigate = { url, title in
                state.updateTab(tab.id) { $0.url = url; if !title.isEmpty { $0.title = title } }
            }
        }
    }

    // MARK: Ações
    private func bookmark(_ s: WebSession) {
        let title = s.title.isEmpty ? (URL(string: s.urlString)?.host ?? s.urlString) : s.title
        state.bookmarks.append(Bookmark(title: title, target: s.urlString, isFolder: false))
        state.scheduleSave(); state.flash("Favorito adicionado")
    }

    private func pickLocalVideo(_ s: WebSession) {
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = false
        p.allowedContentTypes = [.movie, .audio, .mpeg4Movie]
        if p.runModal() == .OK, let u = p.url { s.openLocalFile(u) }
    }

    private func transcribeFile() async {
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = false
        p.allowedContentTypes = [.movie, .audio]
        guard p.runModal() == .OK, let url = p.url else { return }
        busy = true; defer { busy = false }
        state.flash("Transcrevendo…")
        do {
            let text = try await AIClient(settings: state.settings).transcribe(fileURL: url)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            state.flash("Transcrição copiada para a área de transferência (\(text.count) caracteres)")
        } catch { state.flash("\(error.localizedDescription)") }
    }

    @ViewBuilder
    private func credentialsMenu(_ s: WebSession) -> some View {
        let host = URL(string: s.urlString)?.host ?? ""
        let matches = Keychain.accounts(prefix: "cred:").filter { $0.contains(host) && !host.isEmpty }
        if matches.isEmpty {
            Text("Sem credencial salva para este site")
        } else {
            ForEach(matches, id: \.self) { acc in
                Button("Preencher: \(CredentialsView.display(acc))") { fillCredential(acc, s) }
            }
        }
    }

    private func fillCredential(_ account: String, _ s: WebSession) {
        let parts = account.dropFirst(5).split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let pass = Keychain.get(account: account) else { return }
        let payload = (try? JSONSerialization.data(withJSONObject: ["u": parts[1], "p": pass]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let js = """
        (function(c){
          function setv(e,v){var pr=Object.getPrototypeOf(e);var d=Object.getOwnPropertyDescriptor(pr,'value');
            d.set.call(e,v); e.dispatchEvent(new Event('input',{bubbles:true})); e.dispatchEvent(new Event('change',{bubbles:true}));}
          var p=document.querySelector('input[type=password]'); if(!p) return 'sem campo de senha';
          var u=document.querySelector('input[type=email],input[autocomplete=username],input[name*=user i],input[name*=login i],input[type=text]');
          if(u) setv(u,c.u); setv(p,c.p); return 'ok';
        })(\(payload))
        """
        Task { _ = try? await s.evaluate(js); state.flash("Credencial preenchida (a senha não passou pela IA)") }
    }

    /// AutoFill com IA: só campos NÃO sensíveis. Senhas, checkbox e arquivos são ignorados.
    private func autoFill(_ s: WebSession) async {
        busy = true; defer { busy = false }
        let profile = Keychain.get(account: "autofill.profile") ?? ""
        guard !profile.isEmpty else { state.flash("Cadastre seu perfil em Credenciais → Perfil de AutoFill"); return }
        let collect = """
        (function(){var els=[].slice.call(document.querySelectorAll('input,select,textarea')).filter(function(e){
          return ['hidden','password','submit','button','checkbox','radio','file'].indexOf(e.type)<0 && e.offsetParent!==null});
          return JSON.stringify(els.map(function(e,i){e.setAttribute('data-peep-i',i);
            var l=(e.labels&&e.labels[0]?e.labels[0].innerText:'')||e.getAttribute('aria-label')||'';
            return {i:i,tag:e.tagName.toLowerCase(),type:e.type||'',name:e.name||'',id:e.id||'',placeholder:e.placeholder||'',label:l.trim(),
              options:e.tagName==='SELECT'?[].slice.call(e.options).map(function(o){return o.text}):undefined}}))})()
        """
        do {
            guard let fields = try await s.evaluate(collect) as? String else { return }
            let prompt = """
            Dados do usuário:
            \(profile)

            Campos do formulário (JSON):
            \(fields)

            Responda APENAS com um objeto JSON {"<i>": "<valor>"} preenchendo somente os campos \
            que você consegue preencher com segurança a partir dos dados do usuário. Não invente dados.
            """
            let answer = try await AIClient(settings: state.settings).chat([
                ChatMessage(role: .system, content: "Você preenche formulários. Responda somente JSON válido."),
                ChatMessage(role: .user, content: prompt)])
            guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"),
                  let data = String(answer[start...end]).data(using: .utf8),
                  let map = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                state.flash("A IA não devolveu um JSON válido"); return
            }
            let clean = map.compactMapValues { "\($0)" }          // re-serializa: nada da IA vira código
            let json = String(data: try JSONSerialization.data(withJSONObject: clean), encoding: .utf8) ?? "{}"
            let apply = """
            (function(map){for(var k in map){var e=document.querySelector('[data-peep-i="'+k+'"]'); if(!e) continue;
              var proto=e.tagName==='SELECT'?HTMLSelectElement.prototype:(e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype);
              Object.getOwnPropertyDescriptor(proto,'value').set.call(e,map[k]);
              e.dispatchEvent(new Event('input',{bubbles:true})); e.dispatchEvent(new Event('change',{bubbles:true}));}})(\(json))
            """
            _ = try await s.evaluate(apply)
            state.flash("\(clean.count) campos preenchidos. Revise antes de enviar.")
        } catch { state.flash(error.localizedDescription) }
    }
}
