import Foundation
import PeepCore
import CryptoKit

/// Tipo da credencial. `web` é o formato antigo (Keychain "cred:host|user"), usado pelo preenchimento nas abas web.
enum CredKind: String, Codable, CaseIterable, Identifiable {
    case web, ssh, sftp, ftp, mysql, postgres, api
    var id: String { rawValue }

    var label: String {
        switch self {
        case .web: return "Site (web)"
        case .ssh: return "SSH"
        case .sftp: return "SFTP"
        case .ftp: return "FTP"
        case .mysql: return "MySQL"
        case .postgres: return "Postgres"
        case .api: return "API key"
        }
    }

    var icon: String {
        switch self {
        case .web: return "globe"
        case .ssh, .sftp: return "terminal"
        case .ftp: return "folder"
        case .mysql, .postgres: return "cylinder.split.1x2"
        case .api: return "key.horizontal"
        }
    }

    var defaultPort: Int? {
        switch self {
        case .ssh, .sftp: return 22
        case .ftp: return 21
        case .mysql: return 3306
        case .postgres: return 5432
        case .web, .api: return nil
        }
    }

    // Quais campos o formulário mostra
    var usesPort: Bool { defaultPort != nil }
    var usesDatabase: Bool { self == .mysql || self == .postgres }
    var usesKeyFile: Bool { self == .ssh || self == .sftp }
    var usesEnvVar: Bool { self == .api }
    var secretLabel: String { self == .api ? "API key" : (usesKeyFile ? "Senha (opcional se usar chave)" : "Senha") }
}

/// Metadados de uma credencial. Nenhum campo sensível: a senha/chave fica só no Keychain.
struct TypedCredential: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: CredKind
    var name: String = ""
    var host: String = ""
    var port: Int?
    var user: String = ""
    var database: String = ""
    var keyFile: String = ""        // caminho da chave SSH (-i), não a chave em si
    var envVar: String = ""         // API: nome da variável (ex.: OPENAI_API_KEY)
    var legacyAccount: String?      // só para `web`: conta antiga no Keychain

    // Tolerante a campos ausentes (arquivos antigos ou editados à mão)
    init(kind: CredKind) { self.kind = kind }
    init(from dec: Decoder) throws {
        let c = try dec.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decode(CredKind.self, forKey: .kind)) ?? .ssh
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        host = (try? c.decode(String.self, forKey: .host)) ?? ""
        port = try? c.decode(Int.self, forKey: .port)
        user = (try? c.decode(String.self, forKey: .user)) ?? ""
        database = (try? c.decode(String.self, forKey: .database)) ?? ""
        keyFile = (try? c.decode(String.self, forKey: .keyFile)) ?? ""
        envVar = (try? c.decode(String.self, forKey: .envVar)) ?? ""
        legacyAccount = nil
    }
    enum CodingKeys: String, CodingKey { case id, kind, name, host, port, user, database, keyFile, envVar }

    /// Conta no Keychain que guarda o segredo.
    var account: String { legacyAccount ?? "credx:\(id.uuidString)" }
    var secret: String? { Keychain.get(account: account) }
    var hasSecret: Bool { !(secret ?? "").isEmpty }

    var title: String {
        if !name.isEmpty { return name }
        if kind == .api { return envVar.isEmpty ? host : envVar }
        return user.isEmpty ? host : "\(user) @ \(host)"
    }

    var effectivePort: Int? { port ?? kind.defaultPort }

    // MARK: Comandos (colados SEM Enter)

    /// Comando de conexão. Nunca inclui a senha.
    var connectCommand: String? {
        let h = Self.q(host), u = Self.q(user)
        let target = user.isEmpty ? h : "\(u)@\(h)"
        let p = effectivePort ?? 0
        let key = keyFile.isEmpty ? "" : " -i \(Self.q(keyFile))"
        switch kind {
        case .ssh:
            return "ssh \(target)" + (p != 22 ? " -p \(p)" : "") + key
        case .sftp:
            return "sftp" + (p != 22 ? " -P \(p)" : "") + key + " \(target)"
        case .ftp:
            let auth = user.isEmpty ? "" : "\(Self.urlPart(user))@"
            return "ftp " + Self.q("ftp://\(auth)\(host):\(p)/")
        case .mysql:
            var c = "mysql -h \(h) -P \(p)"
            if !user.isEmpty { c += " -u \(u)" }
            c += " -p"
            if !database.isEmpty { c += " \(Self.q(database))" }
            return c
        case .postgres:
            var c = "psql -h \(h) -p \(p)"
            if !user.isEmpty { c += " -U \(u)" }
            if !database.isEmpty { c += " -d \(Self.q(database))" }
            return c + " -W"
        case .api:
            // Lê a chave sem eco e sem ir para o histórico: depois use "Colar senha" + Enter
            let v = Self.envName(envVar.isEmpty ? "API_KEY" : envVar)
            return "read -rs \(v) && export \(v)"
        case .web:
            return nil
        }
    }

    /// Bloco comentado para dar contexto a um agente. Sem a senha.
    var contextBlock: String {
        var l = ["# credencial: \(title) (\(kind.label))"]
        if !host.isEmpty { l.append("# host: \(host)") }
        if let p = effectivePort { l.append("# porta: \(p)") }
        if !user.isEmpty { l.append("# usuário: \(user)") }
        if !database.isEmpty { l.append("# banco: \(database)") }
        if !keyFile.isEmpty { l.append("# chave: \(keyFile)") }
        if !envVar.isEmpty { l.append("# variável: \(envVar)") }
        l.append("# segredo: guardado no Keychain do Peep (não incluído)")
        return l.joined(separator: "\n") + "\n"
    }

    /// Aspas simples de shell quando o valor tem algo além do seguro.
    static func q(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@._:/-+=~")
        if !s.isEmpty, s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func urlPart(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed.subtracting(CharacterSet(charactersIn: ":@"))) ?? s
    }

    static func envName(_ s: String) -> String {
        let ok = s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" }
        let n = String(String.UnicodeScalarView(ok))
        return n.isEmpty ? "API_KEY" : (n.first!.isNumber ? "_" + n : n)
    }
}

/// Arquivo de metadados (sem segredos) + migração tolerante das credenciais web antigas do Keychain.
enum CredentialStore {
    static var fileURL: URL { PeepPaths.supportDirectory.appendingPathComponent("credentials.json") }

    static func load() -> [TypedCredential] {
        var out: [TypedCredential] = []
        if let d = try? Data(contentsOf: fileURL) {
            // Decodifica item a item: um registro estragado não derruba os outros
            if let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] {
                for item in arr {
                    if let data = try? JSONSerialization.data(withJSONObject: item),
                       let c = try? JSONDecoder().decode(TypedCredential.self, from: data), c.kind != .web { out.append(c) }
                }
            }
        }
        // Credenciais web no formato antigo ("cred:host|user") continuam aparecendo
        for acc in Keychain.accounts(prefix: "cred:") {
            let p = acc.dropFirst(5).split(separator: "|", maxSplits: 1).map(String.init)
            var c = TypedCredential(kind: .web)
            c.host = p.first ?? acc
            c.user = p.count == 2 ? p[1] : ""
            c.legacyAccount = acc
            c.id = stableID(acc)   // id estável para a seleção na lista sobreviver ao recarregar
            out.append(c)
        }
        return out.sorted { ($0.kind.rawValue, $0.title.lowercased()) < ($1.kind.rawValue, $1.title.lowercased()) }
    }

    static func stableID(_ s: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(s.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// Grava só os tipados (web vive no Keychain). Arquivo com permissão 0600.
    static func save(_ items: [TypedCredential]) {
        let typed = items.filter { $0.kind != .web }
        guard let d = try? JSONEncoder().encode(typed) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Salva e devolve a conta do Keychain usada (para selecionar o item na lista).
    @discardableResult
    static func add(_ c: TypedCredential, secret: String) -> String {
        if c.kind == .web {
            let acc = "cred:\(c.host.lowercased())|\(c.user)"
            Keychain.set(secret, account: acc)
            return acc
        }
        if !secret.isEmpty { Keychain.set(secret, account: c.account) }
        var all = load(); all.append(c); save(all)
        return c.account
    }

    /// Altera uma credencial que já existe: os dados (host, porta, usuário…) e/ou a senha.
    /// `secret == nil` mantém a senha; texto vazio remove; qualquer outro valor substitui no Keychain.
    /// Devolve `false` se não achou a credencial ou se o Keychain não guardou o valor.
    @discardableResult
    static func update(_ c: TypedCredential, secret: String?) -> Bool {
        if c.kind != .web {
            var all = load().filter { $0.kind != .web }
            guard let i = all.firstIndex(where: { $0.id == c.id }) else { return false }
            all[i] = c
            save(all)
        }
        guard let s = secret else { return true }
        Keychain.set(s, account: c.account)
        // Confere lendo de volta: só diz "salvo" se o Keychain realmente guardou.
        return s.isEmpty ? Keychain.get(account: c.account) == nil : Keychain.get(account: c.account) == s
    }

    static func remove(_ c: TypedCredential) {
        Keychain.delete(account: c.account)
        if c.kind != .web { save(load().filter { $0.id != c.id }) }
    }
}
