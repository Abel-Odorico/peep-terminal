import Foundation

// Regressão: um cliente que desiste antes da resposta (Ctrl+C no `peep ask`, hook morto por timeout)
// não pode derrubar o servidor com SIGPIPE. Sem a correção, este processo morre com código 141.
@main enum SocketTests {
    static func main() throws {
        let path = NSTemporaryDirectory() + "peep-t-\(getpid()).sock"
        let served = DispatchSemaphore(value: 0)
        let server = PeepServer(path: path) { _, reply in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                reply(PeepResponse(ok: true, output: String(repeating: "x", count: 300_000)))
                served.signal()
            }
        }
        try server.start()
        defer { server.stop() }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: 104) { strncpy($0, path, 103) }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        confere(rc == 0, "cliente conecta")
        let line = try JSONEncoder().encode(PeepRequest(cmd: .list)) + Data([10])
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress!, line.count) }
        close(fd)   // desiste antes da resposta

        confere(served.wait(timeout: .now() + 5) == .success, "servidor tenta responder")
        Thread.sleep(forTimeInterval: 0.3)
        // Chegar aqui já prova que o processo sobreviveu. E o servidor segue atendendo:
        let r = try PeepClient.send(PeepRequest(cmd: .list), path: path)
        confere(r.ok, "servidor segue atendendo depois do cliente que desistiu")
        fim("Socket (SIGPIPE)")
    }
}
