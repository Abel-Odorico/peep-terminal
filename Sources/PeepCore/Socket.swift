import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum PeepSocketError: Error, CustomStringConvertible {
    case connectFailed(String)
    case ioFailed
    case badResponse
    case pathTooLong(String)   // sockaddr_un.sun_path tem 104 bytes; truncar criaria o socket no lugar errado

    public var description: String {
        switch self {
        case .connectFailed(let p): return "Não foi possível conectar ao Peep Terminal (\(p)). O app está aberto?"
        case .ioFailed: return "Falha de comunicação com o Peep Terminal."
        case .badResponse: return "Resposta inválida do Peep Terminal."
        case .pathTooLong(let p): return "Caminho do socket longo demais (\(p.utf8.count) de 103 caracteres): \(p)"
        }
    }
}

private func makeAddress(_ path: String) -> (sockaddr_un, socklen_t) {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: maxLen + 1) { dst in
            _ = path.withCString { src in strncpy(dst, src, maxLen) }
        }
    }
    return (addr, socklen_t(MemoryLayout<sockaddr_un>.size))
}

/// Sem isto, escrever num socket que o outro lado já fechou (Ctrl+C no `peep ask`, hook morto por timeout)
/// gera SIGPIPE e o processo inteiro morre — no app, isso derruba todos os terminais abertos.
func ignoreSigpipe(_ fd: Int32) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    var offset = 0
    return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
        while offset < data.count {
            let n = write(fd, raw.baseAddress!.advanced(by: offset), data.count - offset)
            if n <= 0 { return false }
            offset += n
        }
        return true
    }
}

func readLine(_ fd: Int32, maxBytes: Int = 4_000_000) -> Data? {
    var result = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while result.count < maxBytes {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { return result.isEmpty ? nil : result }
        if let nl = buf[0..<n].firstIndex(of: 10) {
            result.append(contentsOf: buf[0..<nl])
            return result
        }
        result.append(contentsOf: buf[0..<n])
    }
    return result
}

/// Cliente usado pelo comando `peep`.
public enum PeepClient {
    public static func send(_ request: PeepRequest, path: String = PeepPaths.socketPath) throws -> PeepResponse {
        do {
            return try sendSocket(request, path: path)
        } catch let err {
            // Se o sandbox bloquear o socket Unix, tenta automaticamente o canal por arquivos (mailbox).
            if let resp = try? sendMailbox(request, dir: PeepPaths.mailboxDirectory) {
                return resp
            }
            throw err
        }
    }

    private static func sendSocket(_ request: PeepRequest, path: String) throws -> PeepResponse {
        guard path.utf8.count < 104 else { throw PeepSocketError.pathTooLong(path) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PeepSocketError.connectFailed(path) }
        defer { close(fd) }
        ignoreSigpipe(fd)
        var (addr, len) = makeAddress(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
        }
        guard rc == 0 else { throw PeepSocketError.connectFailed(path) }
        var payload = try JSONEncoder().encode(request)
        payload.append(10)
        guard writeAll(fd, payload) else { throw PeepSocketError.ioFailed }
        guard let line = readLine(fd) else { throw PeepSocketError.ioFailed }
        guard let resp = try? JSONDecoder().decode(PeepResponse.self, from: line) else {
            throw PeepSocketError.badResponse
        }
        return resp
    }

    private static func sendMailbox(_ request: PeepRequest, dir: String) throws -> PeepResponse {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
            throw PeepSocketError.connectFailed(dir)
        }
        let id = UUID().uuidString.lowercased()
        let base = URL(fileURLWithPath: dir, isDirectory: true)
        let tmp = base.appendingPathComponent("req-\(id).tmp")
        let reqURL = base.appendingPathComponent("req-\(id).json")
        let resURL = base.appendingPathComponent("res-\(id).json")
        let payload = try JSONEncoder().encode(request)
        try payload.write(to: tmp, options: .atomic)
        try fm.moveItem(at: tmp, to: reqURL)
        defer { try? fm.removeItem(at: reqURL); try? fm.removeItem(at: resURL) }

        let deadline = Date().addingTimeInterval(62)
        while Date() < deadline {
            if fm.fileExists(atPath: resURL.path), let data = try? Data(contentsOf: resURL),
               let resp = try? JSONDecoder().decode(PeepResponse.self, from: data) {
                return resp
            }
            usleep(40_000)
        }
        throw PeepSocketError.ioFailed
    }
}

/// Servidor embutido no app: recebe pedidos do `peep` e delega a um handler.
public final class PeepServer {
    private var listenFD: Int32 = -1
    private var running = false
    private let path: String
    private let mailboxDir: String
    private let handler: @Sendable (PeepRequest, @escaping @Sendable (PeepResponse) -> Void) -> Void

    public init(path: String = PeepPaths.socketPath,
                mailboxDir: String = PeepPaths.mailboxDirectory,
                handler: @escaping @Sendable (PeepRequest, @escaping @Sendable (PeepResponse) -> Void) -> Void) {
        self.path = path
        self.mailboxDir = mailboxDir
        self.handler = handler
    }

    public func start() throws {
        guard path.utf8.count < 104 else { throw PeepSocketError.pathTooLong(path) }
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: path).deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(
            atPath: mailboxDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        cleanMailbox()
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PeepSocketError.ioFailed }
        var (addr, len) = makeAddress(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) }
        }
        guard rc == 0 else { close(fd); throw PeepSocketError.connectFailed(path) }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { close(fd); throw PeepSocketError.ioFailed }
        listenFD = fd
        running = true
        let thread = Thread { [weak self] in self?.acceptLoop() }
        thread.name = "peep-socket-accept"
        thread.start()
        let mbThread = Thread { [weak self] in self?.mailboxLoop() }
        mbThread.name = "peep-mailbox-watch"
        mbThread.start()
    }

    public func stop() {
        running = false
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
        unlink(path)
    }

    private func cleanMailbox() {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: mailboxDir, isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return }
        for f in files where f.lastPathComponent.hasPrefix("req-") || f.lastPathComponent.hasPrefix("res-") {
            try? fm.removeItem(at: f)
        }
    }

    private func mailboxLoop() {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: mailboxDir, isDirectory: true)
        while running {
            if let files = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
                for file in files {
                    let name = file.lastPathComponent
                    guard name.hasPrefix("req-"), name.hasSuffix(".json") else { continue }
                    let id = String(name.dropFirst(4).dropLast(5))
                    guard let data = try? Data(contentsOf: file) else { continue }
                    try? fm.removeItem(at: file)
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        self?.serveMailbox(id: id, data: data, base: base)
                    }
                }
            }
            usleep(60_000)
        }
    }

    private func serveMailbox(id: String, data: Data, base: URL) {
        let outTmp = base.appendingPathComponent("res-\(id).tmp")
        let outURL = base.appendingPathComponent("res-\(id).json")
        guard let req = try? JSONDecoder().decode(PeepRequest.self, from: data) else {
            if let err = try? JSONEncoder().encode(PeepResponse.fail(.badRequest, "Pedido inválido")) {
                try? err.write(to: outTmp, options: .atomic)
                try? FileManager.default.moveItem(at: outTmp, to: outURL)
            }
            return
        }
        let sem = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        handler(req) { resp in box.value = resp; sem.signal() }
        _ = sem.wait(timeout: .now() + 60)
        if let out = try? JSONEncoder().encode(box.value) {
            try? out.write(to: outTmp, options: .atomic)
            try? FileManager.default.moveItem(at: outTmp, to: outURL)
        }
    }

    private func acceptLoop() {
        while listenFD >= 0 {
            let client = accept(listenFD, nil, nil)
            if client < 0 { if listenFD < 0 { return }; continue }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.serve(client)
            }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        ignoreSigpipe(client)
        // Cliente que conecta e não manda a linha não prende a thread para sempre.
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard let line = readLine(client),
              let req = try? JSONDecoder().decode(PeepRequest.self, from: line) else {
            _ = writeAll(client, (try? JSONEncoder().encode(PeepResponse.fail(.badRequest, "Pedido inválido"))) ?? Data())
            return
        }
        let sem = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        handler(req) { resp in box.value = resp; sem.signal() }
        // `ask` espera o agente ficar pronto e confirmar o envio (até ~40 s).
        _ = sem.wait(timeout: .now() + 60)
        var out = (try? JSONEncoder().encode(box.value)) ?? Data()
        out.append(10)
        _ = writeAll(client, out)
    }
}

/// O `reply` pode chegar depois do timeout, ao mesmo tempo em que `serve` lê: trava simples.
private final class ResponseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = PeepResponse.fail(.failed, "Sem resposta do app em 60 s. A ação pode ter seguido: não repita; confira com peep read ou peep spawn-status")
    var value: PeepResponse {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
