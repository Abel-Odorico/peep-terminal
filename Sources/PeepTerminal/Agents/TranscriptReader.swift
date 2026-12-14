import Foundation

/// Lê o transcript real (JSONL) de uma sessão do Claude Code para `peep check` e `peep context`,
/// entregando a conversa limpa (sem ruído de TUI/ANSI).
enum TranscriptReader {
    static func read(path: String?, cwd: String, maxMessages: Int, maxChars: Int) -> String? {
        guard let url = resolveTranscriptURL(path: path, cwd: cwd) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }

        var turns: [(role: String, body: String)] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard rawLine.contains("\"message\"") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(rawLine.utf8)) as? [String: Any] else { continue }
            let type = obj["type"] as? String ?? ""
            guard type == "user" || type == "assistant",
                  let msg = obj["message"] as? [String: Any] else { continue }

            let extracted = extractText(from: msg["content"])
            guard !extracted.isEmpty else { continue }
            let roleLabel = type == "assistant" ? "Agente" : "Usuário"
            turns.append((roleLabel, extracted))
        }

        guard !turns.isEmpty else { return nil }
        let slice = turns.suffix(max(1, maxMessages))
        var out = slice.map { "[\($0.role)]\n\($0.body)" }.joined(separator: "\n\n")
        if out.count > maxChars {
            out = "…(início omitido)…\n" + String(out.suffix(maxChars))
        }
        return out
    }

    private static func resolveTranscriptURL(path: String?, cwd: String) -> URL? {
        let fm = FileManager.default
        if let p = path, !p.isEmpty, fm.fileExists(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        // Fallback: procura o .jsonl mais recente na pasta do projeto em ~/.claude/projects/
        let encoded = encodeClaudeProjectDir(cwd)
        let dir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude/projects")
            .appendingPathComponent(encoded)
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let jsonls = files.filter { $0.pathExtension == "jsonl" }
        let newest = jsonls.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        return newest
    }

    private static func encodeClaudeProjectDir(_ cwd: String) -> String {
        let std = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath).standardizedFileURL.path
        return std.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "_", with: "-")
    }

    private static func extractText(from content: Any?) -> String {
        if let s = content as? String {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let blocks = content as? [[String: Any]] else { return "" }
        var parts: [String] = []
        for b in blocks {
            let kind = b["type"] as? String ?? ""
            if kind == "text", let t = b["text"] as? String {
                let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { parts.append(clean) }
            } else if kind == "tool_use", let name = b["name"] as? String {
                parts.append("(\(name))")
            }
        }
        return parts.joined(separator: "\n")
    }
}
