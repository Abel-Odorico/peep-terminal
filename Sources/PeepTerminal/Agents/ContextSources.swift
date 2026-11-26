import Foundation

/// Leitura de pastas e arquivos ligados por cabo a um agente (`peep folder` / `peep file`).
/// Regras: o manifesto mostra só nomes, com teto; `.env` e chaves só saem num glob que os cite explicitamente.
enum ContextSources {
    static let maxManifest = 400
    static let maxReadBytes = 200 * 1024
    private static let skipDirs: Set<String> = [".git", "node_modules", ".build", "build", "DerivedData",
                                                ".next", "dist", "Pods", ".venv", "__pycache__"]

    /// Disco fora da thread principal: pasta grande, arquivo do iCloud baixando ou o pedido de permissão
    /// do macOS (Documents/Desktop) congelariam o app inteiro.
    static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated) { work() }.value
    }

    /// Arquivos que só saem quando o glob pede por eles.
    static func isSensitive(_ rel: String) -> Bool {
        let name = (rel as NSString).lastPathComponent.lowercased()
        return name.hasPrefix(".env") || [".pem", ".key", ".p12", ".pfx", ".keychain", ".keychain-db"].contains { name.hasSuffix($0) }
            || ["id_rsa", "id_ed25519", "id_ecdsa", "id_dsa", ".npmrc", ".netrc", ".pypirc", "credentials",
                ".git-credentials", "secrets.json"].contains(name)
    }

    /// Caminhos relativos dos arquivos da pasta, sem diretórios pesados.
    static func files(in root: String, limit: Int = 5000) -> [String] {
        // Base resolvida (/tmp → /private/tmp, symlink da pasta): senão o caminho relativo sai cortado.
        let base = URL(fileURLWithPath: root).resolvingSymlinksInPath()
        guard let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                                     options: [.skipsPackageDescendants]) else { return [] }
        var out: [String] = []
        for case let url as URL in e {
            if skipDirs.contains(url.lastPathComponent) { e.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let path = url.resolvingSymlinksInPath().path
            guard path.hasPrefix(base.path + "/") else { continue }
            out.append(String(path.dropFirst(base.path.count + 1)))
            if out.count >= limit { break }
        }
        return out.sorted()
    }

    static func manifest(_ root: String) -> String {
        let all = files(in: root)
        var lines = all.prefix(maxManifest).map { $0 }
        if all.count > maxManifest { lines.append("… e mais \(all.count - maxManifest) arquivos (use peep folder read <glob>)") }
        return "\(root)\n" + lines.joined(separator: "\n")
    }

    /// Conteúdo dos arquivos que casam com o glob (fnmatch no caminho relativo e no nome).
    static func read(_ root: String, glob: String) -> String {
        // "Explícito" = o nome pedido começa com .env ou termina em extensão de chave; um glob como "*[.env]*" não conta.
        let g = (glob.lowercased() as NSString).lastPathComponent
        let explicitSensitive = !g.contains("[") && (g.hasPrefix(".env") || g.hasSuffix(".pem") || g.hasSuffix(".key"))
        let realRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().path + "/"
        var out = "", total = 0, skipped = 0
        for rel in files(in: root) {
            let name = (rel as NSString).lastPathComponent
            guard fnmatch(glob, rel, 0) == 0 || fnmatch(glob, name, 0) == 0 else { continue }
            // Symlink para fora da pasta (ex.: notes.md -> ~/.ssh/id_rsa) não sai; o nome checado é o do destino.
            let target = URL(fileURLWithPath: (root as NSString).appendingPathComponent(rel)).resolvingSymlinksInPath()
            guard target.path.hasPrefix(realRoot) else { skipped += 1; continue }
            if (isSensitive(rel) || isSensitive(target.path)) && !explicitSensitive { skipped += 1; continue }
            guard let text = readText(target.path, budget: maxReadBytes - total) else { continue }
            out += "===== \(rel) =====\n\(text)\n"
            total += text.utf8.count
            if total >= maxReadBytes { out += "… limite de \(maxReadBytes / 1024) KB atingido; use um glob mais estreito\n"; break }
        }
        if skipped > 0 { out += "(\(skipped) arquivo(s) sensível(is) ou fora da pasta omitido(s); para .env peça com um glob explícito, ex.: \".env*\")\n" }
        return out.isEmpty ? "nenhum arquivo casa com \(glob)" : out
    }

    /// Texto do arquivo, ou nil se for binário.
    static func readText(_ path: String, budget: Int = maxReadBytes) -> String? {
        guard budget > 0, let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: budget)) ?? Data()
        if data.prefix(4096).contains(0) { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
