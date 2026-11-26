import SwiftUI
import AppKit

/// Cabeçalho padrão das folhas (sheets).
struct SheetHeader: View {
    @Environment(\.dismiss) private var dismiss
    let number: String
    let title: String
    var body: some View {
        HStack {
            SectionLabel(number: number, title: title)
            Spacer()
            Button("Fechar") { dismiss() }.buttonStyle(ADLButtonStyle(prominent: false))
        }
        .padding(16)
        .background(Color.adlPanel)
    }
}

// Snippets: ver Snippets/SnippetLibrary.swift

// MARK: Credenciais (Keychain)
struct CredentialsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @PState private var items = CredentialStore.load()
    @PState private var search = ""
    @PState private var selected: UUID?
    @PState private var draft = TypedCredential(kind: .ssh)
    @PState private var portText = ""
    @PState private var pass = ""
    // Edição de uma credencial que já existe (dados e senha)
    @PState private var editing = false
    @PState private var edit = TypedCredential(kind: .ssh)
    @PState private var editPort = ""
    @PState private var newPass = ""
    @PState private var confirmDelete = false
    @PState private var profileOpen = false
    @PState private var profile = Keychain.get(account: "autofill.profile") ?? ""

    /// Usado pelo menu de preenchimento das abas web (formato antigo "cred:host|user").
    static func display(_ account: String) -> String {
        let p = account.dropFirst(5).split(separator: "|", maxSplits: 1).map(String.init)
        return p.count == 2 ? "\(p[1]) @ \(p[0])" : account
    }

    /// Grupos do seletor de tipo (FTP/SFTP e Banco têm variante).
    private enum Group: CaseIterable {
        case ssh, files, db, api, web
        var title: String {
            switch self { case .ssh: return "SSH"; case .files: return "FTP/SFTP"; case .db: return "Banco"; case .api: return "API key"; case .web: return "Site" }
        }
        var icon: String {
            switch self {
            case .ssh: return "terminal"; case .files: return "folder"; case .db: return "cylinder.split.1x2"
            case .api: return "key.horizontal"; case .web: return "globe"
            }
        }
        var first: CredKind {
            switch self { case .ssh: return .ssh; case .files: return .sftp; case .db: return .mysql; case .api: return .api; case .web: return .web }
        }
        static func of(_ k: CredKind) -> Group {
            switch k { case .ssh: return .ssh; case .sftp, .ftp: return .files; case .mysql, .postgres: return .db; case .api: return .api; case .web: return .web }
        }
    }

    private var filtered: [TypedCredential] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { "\($0.title) \($0.host) \($0.user) \($0.kind.label) \($0.database)".lowercased().contains(q) }
    }

    private var current: TypedCredential? { items.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "05", title: "Credenciais")
            HStack(spacing: 0) {
                sidebar.frame(width: 280)
                Rectangle().fill(Color.adlStroke).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let c = current { detail(c) } else { form }
                        autofill
                    }.padding(18)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.adlBG)
        .peepSheet(900, 600)
    }

    // MARK: Lista (coluna esquerda)
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.adlDim)
                TextField("Buscar", text: $search).textFieldStyle(.plain).font(ADLFont.body(13)).foregroundColor(.adlText)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.adlBG)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button { selected = nil } label: {
                Label("Nova credencial", systemImage: "plus").frame(maxWidth: .infinity)
            }.buttonStyle(ADLButtonStyle(prominent: selected != nil))

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(filtered) { c in listRow(c) }
                }
            }
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nada guardado ainda").font(ADLFont.heading(13)).foregroundColor(.adlText)
                    Text("Guarde acessos SSH, FTP/SFTP, bancos MySQL/Postgres, API keys e logins de sites. A senha fica no Keychain; o app só cola no terminal quando você pede.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 4)
            } else if filtered.isEmpty {
                Text("Nada encontrado para “\(search)”.").font(ADLFont.body(11)).foregroundColor(.adlDim)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.adlPanel)
    }

    private func listRow(_ c: TypedCredential) -> some View {
        let on = c.id == selected
        return Button { selected = c.id; confirmDelete = false; editing = false; newPass = "" } label: {
            HStack(spacing: 10) {
                Image(systemName: c.kind.icon).foregroundColor(on ? .adlGold : .adlDim).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.title).font(ADLFont.heading(12)).foregroundColor(.adlText).lineLimit(1)
                    Text(c.host.isEmpty ? c.kind.label : "\(c.kind.label) · \(c.host)")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(on ? Color.adlPanel2 : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? Color.adlGold.opacity(0.6) : Color.clear))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    // MARK: Detalhe (coluna direita)
    @ViewBuilder private func detail(_ c: TypedCredential) -> some View {
        HStack(spacing: 10) {
            Image(systemName: c.kind.icon).font(.system(size: 20)).foregroundColor(.adlGold)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(ADLFont.title(17)).foregroundColor(.adlText)
                Text(c.kind.label).font(ADLFont.label(11)).foregroundColor(.adlDim)
            }
        }

        PanelCard {
            CardTitle(title: "Ações", hint: "Tudo é colado no terminal ativo sem Enter: você confere e confirma.")
            HStack(spacing: 8) {
                if c.connectCommand != nil {
                    Button { sendToTerminal { CredentialActions.connect(c) } } label: { Label("Conectar", systemImage: "bolt.horizontal") }
                        .buttonStyle(ADLButtonStyle())
                }
                Button { sendToTerminal { CredentialActions.pastePassword(c) } } label: { Label("Colar senha", systemImage: "key") }
                    .buttonStyle(ADLButtonStyle(prominent: false)).disabled(!c.hasSecret)
                Button { sendToTerminal { CredentialActions.injectContext(c) } } label: { Label("Injetar contexto", systemImage: "text.badge.plus") }
                    .buttonStyle(ADLButtonStyle(prominent: false))
                Button { copySecret(c) } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    .buttonStyle(ADLButtonStyle(prominent: false)).disabled(!c.hasSecret)
            }
            if let cmd = c.connectCommand {
                Text(cmd).font(.system(size: 12, design: .monospaced)).foregroundColor(.adlText).textSelection(.enabled)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.adlBG).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if !c.hasSecret { Text("Sem senha salva no Keychain.").font(ADLFont.body(11)).foregroundColor(.adlTerracotta) }
        }

        secretCard(c)

        PanelCard {
            HStack {
                CardTitle(title: "Dados")
                Spacer(minLength: 0)
                if c.kind != .web {
                    Button(editing ? "Cancelar" : "Editar") { if editing { editing = false } else { startEdit(c) } }
                        .buttonStyle(.plain).font(ADLFont.label(11)).foregroundColor(.adlGold)
                }
            }
            if editing && c.kind != .web {
                editFields
                Button { saveEdit() } label: { Label("Salvar alterações", systemImage: "checkmark") }
                    .buttonStyle(ADLButtonStyle())
            } else {
                fieldRow("Host", c.host)
                if let p = c.effectivePort { fieldRow("Porta", String(p)) }
                fieldRow("Usuário", c.user)
                fieldRow("Banco", c.database)
                fieldRow("Chave", c.keyFile)
                fieldRow("Variável", c.envVar)
                fieldRow("Segredo", c.hasSecret ? "•••••••• (Keychain)" : "")
            }
        }

        PanelCard {
            if confirmDelete {
                Text("Excluir “\(c.title)”? A senha também sai do Keychain. Não dá para desfazer.")
                    .font(ADLFont.body(12)).foregroundColor(.adlText)
                HStack {
                    Button("Excluir de vez") {
                        CredentialStore.remove(c); confirmDelete = false; selected = nil; reload()
                        state.flash("Credencial excluída")
                    }.buttonStyle(ADLButtonStyle())
                    Button("Cancelar") { confirmDelete = false }.buttonStyle(ADLButtonStyle(prominent: false))
                }
            } else {
                Button { confirmDelete = true } label: { Label("Excluir credencial", systemImage: "trash") }
                    .buttonStyle(ADLButtonStyle(prominent: false))
            }
        }
    }

    /// Senha de uma credencial que já existe: digitar, colar (⌘V) e trocar. Vai direto para o Keychain.
    private func secretCard(_ c: TypedCredential) -> some View {
        PanelCard {
            CardTitle(title: "Senha",
                      hint: c.hasSecret ? "Já há uma senha no Keychain. Digite ou cole uma nova para trocar."
                                        : "Digite ou cole a senha. Ela vai direto para o Keychain e não fica em arquivo.")
            LabeledInput(label: c.kind.secretLabel, text: $newPass, secure: true)
            HStack(spacing: 8) {
                Button { saveSecret(c) } label: { Label(c.hasSecret ? "Trocar senha" : "Salvar senha", systemImage: "lock") }
                    .buttonStyle(ADLButtonStyle()).disabled(newPass.isEmpty)
                if c.hasSecret {
                    Button { removeSecret(c) } label: { Label("Remover senha", systemImage: "xmark.circle") }
                        .buttonStyle(ADLButtonStyle(prominent: false))
                }
            }
        }
    }

    @ViewBuilder private var editFields: some View {
        let k = edit.kind
        LabeledInput(label: "Nome", text: $edit.name, placeholder: "Opcional, ex.: Produção")
        HStack(alignment: .top, spacing: 10) {
            LabeledInput(label: k == .api ? "Serviço ou URL base" : "Host", text: $edit.host)
            if k.usesPort { LabeledInput(label: "Porta", text: $editPort, placeholder: String(k.defaultPort ?? 0), maxWidth: 110) }
        }
        if k != .api { LabeledInput(label: "Usuário", text: $edit.user) }
        if k.usesDatabase { LabeledInput(label: "Banco", text: $edit.database, placeholder: "Opcional") }
        if k.usesKeyFile { LabeledInput(label: "Arquivo de chave", text: $edit.keyFile, placeholder: "Opcional, ex.: ~/.ssh/id_ed25519", mono: true) }
        if k.usesEnvVar { LabeledInput(label: "Variável de ambiente", text: $edit.envVar, placeholder: "OPENAI_API_KEY", mono: true) }
    }

    @ViewBuilder private func fieldRow(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label.uppercased()).font(ADLFont.label(10)).tracking(0.8).foregroundColor(.adlDim).frame(width: 80, alignment: .leading)
                Text(value).font(ADLFont.body(13)).foregroundColor(.adlText).textSelection(.enabled)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Formulário de nova credencial
    @ViewBuilder private var form: some View {
        Text("Nova credencial").font(ADLFont.title(17)).foregroundColor(.adlText)
        let k = draft.kind
        let g = Group.of(k)

        PanelCard {
            CardTitle(title: "Tipo")
            HStack(spacing: 8) {
                ForEach(Group.allCases, id: \.self) { item in
                    ChoiceChip(title: item.title, icon: item.icon, selected: item == g) { setKind(item.first) }
                }
            }
            if g == .files || g == .db {
                Picker("", selection: Binding(get: { draft.kind }, set: { setKind($0) })) {
                    ForEach(g == .files ? [CredKind.sftp, .ftp] : [CredKind.mysql, .postgres]) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            }
        }

        PanelCard {
            CardTitle(title: "Conexão", hint: k == .web ? "Usado para preencher login nas abas web." : nil)
            if k != .web { LabeledInput(label: "Nome", text: $draft.name, placeholder: "Opcional, ex.: Produção") }
            HStack(alignment: .top, spacing: 10) {
                LabeledInput(label: k == .web ? "Site" : (k == .api ? "Serviço ou URL base" : "Host"), text: $draft.host,
                             placeholder: k == .web ? "github.com" : (k == .api ? "Opcional" : "servidor.exemplo.com"))
                if k.usesPort {
                    LabeledInput(label: "Porta", text: $portText, placeholder: String(k.defaultPort ?? 0), maxWidth: 110)
                }
            }
            if k != .api { LabeledInput(label: k == .web ? "Usuário ou e-mail" : "Usuário", text: $draft.user) }
            if k.usesDatabase { LabeledInput(label: "Banco", text: $draft.database, placeholder: "Opcional") }
            if k.usesKeyFile { LabeledInput(label: "Arquivo de chave", text: $draft.keyFile, placeholder: "Opcional, ex.: ~/.ssh/id_ed25519", mono: true) }
            if k.usesEnvVar { LabeledInput(label: "Variável de ambiente", text: $draft.envVar, placeholder: "OPENAI_API_KEY", mono: true) }
        }

        PanelCard {
            CardTitle(title: "Segredo", hint: "Vai direto para o Keychain do macOS. Não é gravado em arquivo nem enviado à IA.")
            LabeledInput(label: k.secretLabel, text: $pass, secure: true)
            Button { save() } label: { Label("Salvar no Keychain", systemImage: "lock") }.buttonStyle(ADLButtonStyle())
        }
    }

    private func setKind(_ k: CredKind) { draft.kind = k; portText = "" }

    // MARK: AutoFill (recolhível)
    private var autofill: some View {
        PanelCard {
            Button { profileOpen.toggle() } label: {
                HStack {
                    Image(systemName: profileOpen ? "chevron.down" : "chevron.right").foregroundColor(.adlDim).frame(width: 12)
                    CardTitle(title: "Perfil de AutoFill", hint: "Dados que a IA usa para preencher formulários web. Este texto vai ao provedor de IA. Não inclua senhas.")
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if profileOpen {
                TextEditor(text: $profile).font(.system(size: 12, design: .monospaced)).foregroundColor(.adlText)
                    .scrollContentBackground(.hidden).padding(6).frame(height: 120)
                    .background(Color.adlBG)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.adlStroke))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Button("Salvar perfil") { Keychain.set(profile, account: "autofill.profile"); state.flash("Perfil salvo no Keychain") }
                    .buttonStyle(ADLButtonStyle(prominent: false))
            }
        }
    }

    // MARK: Lógica
    private func save() {
        var c = draft
        c.id = UUID()
        c.host = c.host.trimmingCharacters(in: .whitespacesAndNewlines)
        c.user = c.user.trimmingCharacters(in: .whitespacesAndNewlines)
        c.port = Int(portText.trimmingCharacters(in: .whitespaces))
        switch c.kind {
        case .web: guard !c.host.isEmpty, !c.user.isEmpty, !pass.isEmpty else { state.flash("Preencha site, usuário e senha"); return }
        case .api: guard !pass.isEmpty, !(c.envVar.isEmpty && c.host.isEmpty && c.name.isEmpty) else { state.flash("Informe a API key e um nome ou variável"); return }
        default: guard !c.host.isEmpty else { state.flash("Informe o host"); return }
        }
        let acc = CredentialStore.add(c, secret: pass)
        draft = TypedCredential(kind: c.kind); portText = ""; pass = ""
        reload()
        selected = items.first { $0.account == acc }?.id
        state.flash("Credencial salva")
    }

    private func reload() { items = CredentialStore.load() }

    /// Envia ao terminal ativo e fecha esta janela, que cobre o terminal. Sem terminal ativo, ela fica aberta e mostra o aviso.
    private func sendToTerminal(_ action: () -> String) {
        let hadTarget = CredentialActions.hasTarget
        let msg = action()
        state.flash(msg)
        guard hadTarget, msg.hasPrefix("Comando") || msg.hasPrefix("Senha enviada") || msg.hasPrefix("Contexto") else { return }
        dismiss()
    }

    private func startEdit(_ c: TypedCredential) {
        edit = c
        editPort = c.port.map(String.init) ?? ""
        editing = true
    }

    private func saveEdit() {
        var c = edit
        c.host = c.host.trimmingCharacters(in: .whitespacesAndNewlines)
        c.user = c.user.trimmingCharacters(in: .whitespacesAndNewlines)
        c.port = Int(editPort.trimmingCharacters(in: .whitespaces))
        if c.kind != .api, c.host.isEmpty { state.flash("Informe o host"); return }
        guard CredentialStore.update(c, secret: nil) else { state.flash("Não achei a credencial para salvar"); return }
        editing = false
        reload()
        state.flash("Alterações salvas")
    }

    private func saveSecret(_ c: TypedCredential) {
        // Colar costuma trazer uma quebra de linha no fim; a senha em si não é alterada.
        let value = newPass.trimmingCharacters(in: .newlines)
        guard !value.isEmpty else { return }
        let ok = CredentialStore.update(c, secret: value)
        newPass = ""
        reload()
        state.flash(ok ? "Senha salva no Keychain" : "O Keychain não guardou a senha. Tente de novo")
    }

    private func removeSecret(_ c: TypedCredential) {
        let ok = CredentialStore.update(c, secret: "")
        reload()
        state.flash(ok ? "Senha removida do Keychain" : "Não consegui remover a senha")
    }

    private func copySecret(_ c: TypedCredential) {
        guard let p = c.secret else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p, forType: .string)
        state.flash("Senha copiada (limpa em 30 s)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if NSPasteboard.general.string(forType: .string) == p { NSPasteboard.general.clearContents() }
        }
    }
}

// MARK: Favoritos e portais
struct BookmarksView: View {
    @EnvironmentObject var state: AppState
    @PState private var title = ""
    @PState private var target = ""
    @PState private var isFolder = false
    @PState private var script = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "02", title: "Favoritos e portais")
            List {
                ForEach(state.bookmarks) { b in
                    HStack {
                        Image(systemName: b.isFolder ? "folder" : (b.script.isEmpty ? "star" : "bolt.fill")).foregroundColor(.adlGold)
                        VStack(alignment: .leading) {
                            Text(b.title).font(ADLFont.heading(13))
                            Text(b.target).font(ADLFont.body(11)).foregroundColor(.adlDim).lineLimit(1)
                        }
                        Spacer()
                        Button { state.bookmarks.removeAll { $0.id == b.id }; state.scheduleSave() } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $isFolder) { Text("Site").tag(false); Text("Pasta").tag(true) }
                    .pickerStyle(.segmented).frame(width: 160).labelsHidden()
                TextField("Nome", text: $title).textFieldStyle(.roundedBorder)
                TextField(isFolder ? "/caminho/da/pasta" : "https://…", text: $target).textFieldStyle(.roundedBorder)
                if !isFolder {
                    Text("Portal (opcional): JavaScript executado depois que a página carrega, para automatizar cliques e preenchimentos.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim)
                    TextEditor(text: $script).font(.system(size: 12, design: .monospaced)).frame(height: 70)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.adlStroke))
                }
                Button("Adicionar") {
                    guard !title.isEmpty, !target.isEmpty else { return }
                    state.bookmarks.append(Bookmark(title: title, target: target, isFolder: isFolder, script: isFolder ? "" : script))
                    state.scheduleSave(); title = ""; target = ""; script = ""
                }.buttonStyle(ADLButtonStyle())
            }.padding(16)
        }
    }
}

// Skills / Agents / MCPs: ver SkillsBrowser.swift

// MARK: Acesso remoto
struct RemoteView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var remote: RemoteServer
    @ObservedObject private var tunnel: CloudflareTunnel
    @PState private var qrIndex = 0
    @PState private var hasPassword = RemoteAuth.shared.hasPassword
    @PState private var pw1 = ""
    @PState private var pw2 = ""
    @PState private var tunnelToken = ""

    init() {
        _remote = ObservedObject(wrappedValue: AppState.shared.remote)
        _tunnel = ObservedObject(wrappedValue: AppState.shared.remote.tunnel)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(number: "05", title: "Acesso remoto")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusCard
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 14) {
                            lanCard
                            passwordCard
                            tunnelCard
                        }.frame(maxWidth: .infinity)
                        qrCard.frame(width: 260)
                    }
                }.padding(18)
            }
        }
        .background(Color.adlBG)
        .peepSheet(860, 620)
    }

    // MARK: Estado (topo)
    private var statusCard: some View {
        let (color, title, sub): (Color, String, String) = {
            if case .failed(let e) = tunnel.status { return (.adlTerracotta, "Túnel com erro", e) }
            if let e = remote.lastError, !remote.running { return (.adlTerracotta, "Erro", e) }
            if let u = tunnel.publicURL { return (.adlGold, "Túnel no ar", "Acessível de qualquer rede em \(u)") }
            if tunnel.status == .connecting { return (.adlSand, "Conectando o túnel…", "Aguardando o link da Cloudflare") }
            if remote.running { return (.adlSand, "Rede local", "Só quem está no mesmo Wi-Fi alcança a porta \(settings.remotePort)") }
            return (.adlDim, "Desligado", "Ninguém consegue acessar seus terminais de fora")
        }()
        return PanelCard {
            HStack(spacing: 12) {
                StatusDot(color: color).scaleEffect(1.3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(ADLFont.heading(15)).foregroundColor(.adlText)
                    Text(sub).font(ADLFont.body(12)).foregroundColor(.adlDim).lineLimit(2)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: hasPassword ? "lock.fill" : "lock.open").foregroundColor(hasPassword ? .adlGold : .adlDim)
                    Text(hasPassword ? "Com senha" : "Só token").font(ADLFont.label(11)).foregroundColor(.adlDim)
                }
            }
        }
    }

    // MARK: Rede local
    private var lanCard: some View {
        PanelCard {
            CardTitle(title: "Rede local",
                      hint: "Quem tiver o link (ele contém um token secreto) e alcançar esta porta digita nos seus terminais. Na rede local a conexão é HTTP sem criptografia: use só em rede confiável ou por VPN/Tailscale.")
            Toggle("Ativar acesso remoto", isOn: Binding(
                get: { settings.remoteEnabled },
                set: { on in settings.remoteEnabled = on; on ? remote.start() : remote.stop() }))
                .font(ADLFont.body(13)).foregroundColor(.adlText)
            Stepper("Porta: \(String(settings.remotePort))", value: $settings.remotePort, in: 1024...65000)
                .font(ADLFont.body(13)).foregroundColor(.adlText)
                .disabled(remote.running || tunnel.isActive)
            if let e = remote.lastError {
                Text(e).font(ADLFont.body(12)).foregroundColor(.adlTerracotta).fixedSize(horizontal: false, vertical: true)
            }
            Button("Gerar novo token (invalida links antigos)") {
                let was = remote.running, tun = tunnel.isActive
                remote.stop(); RemoteServer.regenerateToken()
                if was { remote.start() }
                if tun { remote.startTunnel() }
            }.buttonStyle(ADLButtonStyle(prominent: false))
        }
    }

    // MARK: Senha (2ª camada)
    private var passwordCard: some View {
        PanelCard {
            CardTitle(title: "Senha de acesso",
                      hint: "Segunda camada além do token: o celular pede esta senha antes de mostrar os terminais. Depois de 5 erros, o endereço fica bloqueado por 5 minutos. Sem senha, a rede local funciona só com o token.")
            HStack(alignment: .top, spacing: 10) {
                LabeledInput(label: hasPassword ? "Nova senha" : "Senha", text: $pw1, placeholder: "mín. 8 caracteres", secure: true)
                LabeledInput(label: "Repita", text: $pw2, secure: true)
            }
            HStack {
                Button(hasPassword ? "Trocar senha" : "Definir senha") {
                    guard pw1.count >= 8 else { state.flash("A senha precisa de pelo menos 8 caracteres"); return }
                    guard pw1 == pw2 else { state.flash("As senhas não conferem"); return }
                    RemoteAuth.shared.setPassword(pw1); pw1 = ""; pw2 = ""
                    hasPassword = true; state.flash("Senha salva. Sessões abertas no celular foram encerradas.")
                }.buttonStyle(ADLButtonStyle())
                if hasPassword {
                    Button("Remover senha") {
                        // Sem senha não há túnel público
                        if tunnel.isActive { remote.stopTunnel() }
                        RemoteAuth.shared.clearPassword(); hasPassword = false
                        state.flash("Senha removida. O túnel foi desligado.")
                    }.buttonStyle(ADLButtonStyle(prominent: false))
                }
                Spacer()
                Text(hasPassword ? "Guardada no Keychain como hash" : "Nenhuma senha definida")
                    .font(ADLFont.body(11)).foregroundColor(.adlDim)
            }
        }
    }

    // MARK: Túnel Cloudflare
    private var tunnelCard: some View {
        PanelCard {
            CardTitle(title: "Acessar de qualquer rede",
                      hint: "Publica este acesso por um túnel Cloudflare com HTTPS, sem abrir portas no roteador. O túnel só liga com a senha de acesso definida: o link fica alcançável pela internet e a senha é o que barra quem não deveria entrar.")

            if tunnel.binary == nil {
                Text("O cloudflared não está instalado. No Terminal, rode:").font(ADLFont.body(12)).foregroundColor(.adlText)
                Text("brew install cloudflared").font(.system(size: 12, design: .monospaced)).foregroundColor(.adlText)
                    .textSelection(.enabled).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.adlBG).clipShape(RoundedRectangle(cornerRadius: 6))
                Button("Verificar de novo") { tunnel.refreshBinary() }.buttonStyle(ADLButtonStyle(prominent: false))
            } else {
                HStack(spacing: 8) {
                    ForEach(CloudflareTunnel.Mode.allCases) { m in
                        ChoiceChip(title: m.label, icon: m == .quick ? "shuffle" : "globe", selected: tunnel.mode == m) {
                            if !tunnel.isActive { tunnel.mode = m }
                        }
                    }
                }
                if tunnel.mode == .quick {
                    Text("Gera um endereço https://….trycloudflare.com novo a cada vez. Não precisa de conta.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim)
                } else {
                    Text("Túnel nomeado da sua conta Cloudflare apontando para http://localhost:\(String(settings.remotePort)). A porta é fixa: se estiver ocupada, o app avisa em vez de trocar.")
                        .font(ADLFont.body(11)).foregroundColor(.adlDim).fixedSize(horizontal: false, vertical: true)
                    LabeledInput(label: "Hostname", text: $tunnel.hostname, placeholder: "terminal.seudominio.com")
                        .disabled(tunnel.isActive)
                    HStack(alignment: .bottom, spacing: 8) {
                        LabeledInput(label: "Token do túnel", text: $tunnelToken,
                                     placeholder: tunnel.hasToken ? "Salvo no Keychain (cole outro para trocar)" : "Cole o token", secure: true)
                        Button("Salvar token") {
                            guard !tunnelToken.isEmpty else { return }
                            tunnel.saveToken(tunnelToken); tunnelToken = ""; state.flash("Token do túnel salvo no Keychain")
                        }.buttonStyle(ADLButtonStyle(prominent: false))
                    }
                }
                HStack(spacing: 10) {
                    if tunnel.isActive {
                        Button("Desligar túnel") { remote.stopTunnel() }.buttonStyle(ADLButtonStyle())
                    } else {
                        Button("Ligar túnel") { remote.startTunnel() }.buttonStyle(ADLButtonStyle()).disabled(!hasPassword)
                    }
                    tunnelStatus
                }
                if !hasPassword {
                    Text("Defina a senha de acesso para liberar o túnel.").font(ADLFont.body(11)).foregroundColor(.adlTerracotta)
                }
            }
        }
    }

    @ViewBuilder private var tunnelStatus: some View {
        switch tunnel.status {
        case .off: Text("Desligado").font(ADLFont.body(12)).foregroundColor(.adlDim)
        case .connecting:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Conectando…").font(ADLFont.body(12)).foregroundColor(.adlText) }
        case .connected(let u): Text(u).font(ADLFont.body(12)).foregroundColor(.adlGold).textSelection(.enabled).lineLimit(1)
        case .failed(let e): Text(e).font(ADLFont.body(12)).foregroundColor(.adlTerracotta).lineLimit(3)
        }
    }

    // MARK: QR (coluna direita)
    private var qrCard: some View {
        let links = remote.running ? remote.allURLs : []
        let i = links.isEmpty ? 0 : min(qrIndex, links.count - 1)
        return PanelCard {
            CardTitle(title: "Abrir no celular", hint: links.isEmpty ? "Ligue o acesso remoto para gerar o QR." : "Aponte a câmera do celular.")
            if !links.isEmpty {
                if links.count > 1 {
                    Picker("", selection: $qrIndex) {
                        ForEach(links.indices, id: \.self) { j in
                            Text(j == 0 && tunnel.publicURL != nil ? "Túnel (https)" : (URL(string: links[j])?.host ?? links[j])).tag(j)
                        }
                    }.labelsHidden()
                }
                if let img = RemoteServer.qr(links[i]) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 220, height: 220)
                        .padding(6).background(Color.adlWarmWhite).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(links[i], forType: .string); state.flash("Link copiado") } label: {
                    Label("Copiar link", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                }.buttonStyle(ADLButtonStyle(prominent: false))
                Text("O link contém o token. Não compartilhe.").font(ADLFont.body(10)).foregroundColor(.adlDim)
            } else {
                Image(systemName: "qrcode").font(.system(size: 64)).foregroundColor(.adlStroke)
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
    }
}
