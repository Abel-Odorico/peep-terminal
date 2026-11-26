import AppKit

/// Instala o Handy (https://github.com/cjpais/Handy, MIT) a partir da release oficial no GitHub.
/// O app é baixado como veio (notarizado pelo autor), conferido pelo Team ID dele e copiado para /Applications
/// (ou ~/Applications se não houver permissão). Nada é embutido no pacote do Peep nem reassinado.
@MainActor
final class HandyInstaller: ObservableObject {
    static let shared = HandyInstaller()

    enum Status: Equatable {
        case idle
        case working(String)
        case done
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    var isWorking: Bool { if case .working = status { return true } else { return false } }

    /// Team ID do desenvolvedor do Handy (Developer ID de Christopher Pais). Só instalamos se a assinatura bater.
    nonisolated private static let teamID = "UWFLB4GC25"
    private static let releaseAPI = URL(string: "https://api.github.com/repos/cjpais/Handy/releases/latest")!
    /// Teto de segurança: o pacote oficial tem ~15 MB.
    private static let maxBytes: Int64 = 200_000_000

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let size: Int64; let browser_download_url: URL }
        let tag_name: String
        let assets: [Asset]
    }

    private static var assetName: String {
        #if arch(arm64)
        "Handy_aarch64.app.tar.gz"
        #else
        "Handy_x64.app.tar.gz"
        #endif
    }

    func install() {
        guard !isWorking else { return }
        if HandyBridge.isInstalled { status = .done; return }
        status = .working("Procurando a versão mais recente…")
        Task { @MainActor in
            do {
                let url = try await run()
                status = .done
                NSWorkspace.shared.open(url)
            } catch {
                status = .failed((error as? InstallError)?.message ?? error.localizedDescription)
            }
        }
    }

    private struct InstallError: Error { let message: String }

    private func run() async throws -> URL {
        var req = URLRequest(url: Self.releaseAPI)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 20
        let (data, _) = try await URLSession.shared.data(for: req)
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let asset = release.assets.first(where: { $0.name == Self.assetName }) else {
            throw InstallError(message: "A release \(release.tag_name) do Handy não tem o pacote para este Mac.")
        }
        guard asset.size > 0, asset.size <= Self.maxBytes else {
            throw InstallError(message: "O pacote do Handy tem um tamanho inesperado; cancelei por segurança.")
        }

        status = .working("Baixando o Handy \(release.tag_name) (\(ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)))…")
        let (tmpFile, response) = try await URLSession.shared.download(from: asset.browser_download_url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw InstallError(message: "Não consegui baixar o Handy (verifique a conexão).")
        }

        status = .working("Conferindo e instalando…")
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("peep-handy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: workDir)
            try? FileManager.default.removeItem(at: tmpFile)
        }
        let archive = workDir.appendingPathComponent("handy.tar.gz")
        let extracted = workDir.appendingPathComponent("out")
        try FileManager.default.moveItem(at: tmpFile, to: archive)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)

        let destination = try await Task.detached(priority: .userInitiated) { () throws -> URL in
            try Self.sh("/usr/bin/tar", ["-xzf", archive.path, "-C", extracted.path])
            let app = extracted.appendingPathComponent("Handy.app")
            guard FileManager.default.fileExists(atPath: app.path) else {
                throw InstallError(message: "O pacote baixado não contém o Handy.app.")
            }
            // Assinatura íntegra e emitida pelo desenvolvedor do Handy.
            let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(Self.teamID)\""
            do {
                try Self.sh("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--test-requirement==\(requirement)", app.path])
            } catch {
                throw InstallError(message: "A assinatura do Handy não confere com a do desenvolvedor; não instalei.")
            }
            return try Self.place(app)
        }.value
        return destination
    }

    /// Copia para /Applications; sem permissão, usa ~/Applications.
    nonisolated private static func place(_ app: URL) throws -> URL {
        let fm = FileManager.default
        let candidates = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                          fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
        var lastError: Error?
        for dir in candidates {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent("Handy.app")
                guard !fm.fileExists(atPath: dest.path) else { return dest }   // nunca sobrescreve
                try sh("/usr/bin/ditto", [app.path, dest.path])
                return dest
            } catch { lastError = error }
        }
        throw InstallError(message: "Não consegui copiar o Handy para Aplicativos: \(lastError?.localizedDescription ?? "erro desconhecido").")
    }

    @discardableResult
    nonisolated private static func sh(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else { throw InstallError(message: text) }
        return text
    }
}
