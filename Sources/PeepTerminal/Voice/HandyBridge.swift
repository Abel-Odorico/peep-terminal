import AppKit
import SQLite3

/// Integração com o Handy (https://github.com/cjpais/Handy, MIT): ditado offline.
/// O Peep não grava nem transcreve nada aqui: aciona o Handy pela CLI dele (`--toggle-transcription`),
/// que cola o texto no app em foco, e lê o histórico do próprio Handy para copiar/colar o último ditado.
enum HandyBridge {
    static let bundleID = "com.pais.handy"

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var isInstalled: Bool { appURL != nil }
    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    private static var executable: URL? {
        appURL?.appendingPathComponent("Contents/MacOS/handy")
    }

    /// Histórico de transcrições do Handy (SQLite, somente leitura aqui).
    private static var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(bundleID)/history.db")
    }

    enum Command: String { case toggle = "--toggle-transcription", cancel = "--cancel" }

    /// Envia o comando à instância do Handy (se ele estiver fechado, `toggle` abre e já começa a gravar).
    /// Não espera o processo: a CLI só repassa o comando e sai.
    @discardableResult
    static func send(_ command: Command) -> Bool {
        guard let exe = executable, FileManager.default.isExecutableFile(atPath: exe.path) else { return false }
        let p = Process()
        p.executableURL = exe
        p.arguments = [command.rawValue]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        return true
    }

    /// Texto do último ditado (o pós-processado, se houver). Lê fora da thread principal.
    static func lastTranscription() async -> String? {
        let url = historyURL
        return await Task.detached(priority: .userInitiated) { query(url) }.value
    }

    nonisolated private static func query(_ url: URL) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)
        let sql = "SELECT COALESCE(NULLIF(post_processed_text, ''), transcription_text) FROM transcription_history ORDER BY id DESC LIMIT 1"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        let text = String(cString: c).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
