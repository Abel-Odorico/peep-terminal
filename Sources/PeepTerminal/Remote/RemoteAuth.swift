import Foundation
import CommonCrypto
import Security

/// Segunda camada do acesso remoto: senha definida pelo usuário + limite de tentativas por IP.
/// A senha não fica em texto puro: o Keychain guarda só sal + PBKDF2-SHA256.
/// Depois do login, o celular recebe uma sessão aleatória (só em memória) e não reenvia a senha.
final class RemoteAuth: @unchecked Sendable {
    static let shared = RemoteAuth()

    private static let account = "remote.password"
    private static let iterations: UInt32 = 120_000
    static let maxFailures = 5
    static let blockSeconds: TimeInterval = 5 * 60
    static let sessionTTL: TimeInterval = 12 * 60 * 60

    private let lock = NSLock()
    private var stored: (salt: Data, hash: Data)?
    private var sessions: [String: Date] = [:]
    private var failures: [String: (count: Int, last: Date, blockedUntil: Date?)] = [:]

    private init() { stored = Self.load() }

    // MARK: Senha

    var hasPassword: Bool { lock.lock(); defer { lock.unlock() }; return stored != nil }

    /// Define (ou troca) a senha. Derruba as sessões abertas.
    func setPassword(_ password: String) {
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let hash = Self.derive(password, salt: salt)
        Keychain.set(salt.base64EncodedString() + "$" + hash.base64EncodedString(), account: Self.account)
        lock.lock(); stored = (salt, hash); sessions = [:]; lock.unlock()
    }

    func clearPassword() {
        Keychain.delete(account: Self.account)
        lock.lock(); stored = nil; sessions = [:]; lock.unlock()
    }

    private static func load() -> (Data, Data)? {
        guard let raw = Keychain.get(account: account) else { return nil }
        let p = raw.split(separator: "$").map(String.init)
        guard p.count == 2, let s = Data(base64Encoded: p[0]), let h = Data(base64Encoded: p[1]) else { return nil }
        return (s, h)
    }

    private static func derive(_ password: String, salt: Data) -> Data {
        let pw = Array(password.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        salt.withUnsafeBytes { s in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     pw.map { Int8(bitPattern: $0) }, pw.count,
                                     s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                     &out, out.count)
        }
        return Data(out)
    }

    // MARK: Limite de tentativas

    /// Segundos restantes de bloqueio para este IP (0 = liberado).
    func blockedFor(_ ip: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let until = failures[ip]?.blockedUntil else { return 0 }
        let left = until.timeIntervalSinceNow
        if left <= 0 { failures[ip] = nil; return 0 }
        return Int(left.rounded(.up))
    }

    /// Conta um erro (token ou senha). Na 5ª falha, bloqueia o IP por alguns minutos.
    func recordFailure(_ ip: String) {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        var f = failures[ip] ?? (0, now, nil)
        if now.timeIntervalSince(f.last) > 15 * 60 { f.count = 0 }   // erros antigos expiram
        f.count += 1; f.last = now
        if f.count >= Self.maxFailures { f.blockedUntil = now.addingTimeInterval(Self.blockSeconds); f.count = 0 }
        failures[ip] = f
        // Teto de memória: descarta entradas velhas
        if failures.count > 2000 {
            failures = failures.filter { now.timeIntervalSince($0.value.last) < Self.blockSeconds * 3 }
        }
    }

    private func clearFailures(_ ip: String) { failures[ip] = nil }

    // MARK: Login e sessões

    enum LoginResult { case ok(String), wrong, blocked(Int), noPassword }

    func login(_ password: String, ip: String) -> LoginResult {
        let wait = blockedFor(ip)
        if wait > 0 { return .blocked(wait) }
        lock.lock(); let st = stored; lock.unlock()
        guard let st else { return .noPassword }
        let attempt = Self.derive(password, salt: st.salt)
        guard Self.constantTimeEqual(Array(attempt), Array(st.hash)) else {
            recordFailure(ip)
            let after = blockedFor(ip)
            return after > 0 ? .blocked(after) : .wrong
        }
        let s = Self.randomToken()
        lock.lock()
        clearFailures(ip)
        let now = Date()
        sessions = sessions.filter { $0.value > now }
        sessions[s] = now.addingTimeInterval(Self.sessionTTL)
        lock.unlock()
        return .ok(s)
    }

    func validSession(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        // Compara contra todas em tempo constante (poucas sessões, custo desprezível)
        var hit = false
        for (k, exp) in sessions where exp > now {
            if Self.constantTimeEqual(Array(k.utf8), Array(s.utf8)) { hit = true }
        }
        return hit
    }

    func dropSessions() { lock.lock(); sessions = [:]; lock.unlock() }

    // MARK: Utilitários

    static func randomToken(bytes n: Int = 24) -> String {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return Data(b).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func constantTimeEqual(_ x: [UInt8], _ y: [UInt8]) -> Bool {
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
