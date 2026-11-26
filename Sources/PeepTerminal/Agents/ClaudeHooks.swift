import Foundation
import PeepCore

/// Hooks do Claude Code que avisam o app sobre o que o agente faz (`peep event …`).
/// Vão num settings.json próprio, passado com `claude --settings`, sem tocar nos ajustes do usuário.
enum ClaudeHooks {
    /// Grava o arquivo de hooks e devolve o caminho. `nil` se não houver `peep` para chamar.
    static func settingsFile(peepPath: String?) -> String? {
        guard let peep = peepPath, FileManager.default.isExecutableFile(atPath: peep) else { return nil }
        let q = shellQuote(peep)
        func hook(_ kind: String, matcher: String? = nil, timeout: Int = 5) -> [[String: Any]] {
            var entry: [String: Any] = ["hooks": [["type": "command", "command": "\(q) event \(kind)", "timeout": timeout]]]
            if let matcher { entry["matcher"] = matcher }
            return [entry]
        }
        // `peep` é o mensageiro do próprio app: sem esta liberação, cada `peep ask/check` de um agente
        // para numa aprovação e o time não anda. Nada além do `peep` é liberado aqui.
        let settings: [String: Any] = [
            "permissions": ["allow": ["Bash(peep:*)", "Bash(peep *)"]],
            "hooks": [
            "UserPromptSubmit": hook("prompt"),
            "PreToolUse": hook("tool", matcher: "*"),
            "Stop": hook("stop"),
            // Aprovar ou negar pelo Peep Office. O diálogo do terminal segue valendo: quem responder primeiro decide.
            "PermissionRequest": hook("permission", matcher: "*", timeout: 340),
        ]]
        let dir = PeepPaths.supportDirectory.appendingPathComponent("hooks", isDirectory: true)
        let url = dir.appendingPathComponent("claude-settings.json")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
