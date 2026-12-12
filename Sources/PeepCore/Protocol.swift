import Foundation

/// Versão do protocolo entre o `peep` e o app. v1 não mandava `v`; o app aceita os dois.
public let peepProtocolVersion = 2

public enum PeepCommand: String, Codable, Sendable {
    case list, ask, read, new, title, broadcast
    case event      // v2: chamado pelos hooks da CLI (prompt | tool | stop)
    case events     // v2: lê o histórico de eventos dos agentes
    // P1
    case check, context, connect, role, note, folder, file, skill, spawn, spawnStatus = "spawn-status", portal
    // P2: tarefas com dependência e diagnóstico
    case task, doctor
}

/// Erros tipados do v2, para scripts e agentes decidirem o que fazer sem ler a mensagem.
public enum PeepErrorCode: String, Codable, Sendable {
    case badRequest, notFound, pureShell, notReady, unconfirmed, failed, unknownCommand
}

/// Mensagem enviada pelo comando `peep` ao app (uma linha JSON por requisição).
public struct PeepRequest: Codable, Sendable {
    public var v: Int?
    public var cmd: String          // ver PeepCommand
    public var target: String?      // id curto ou título do terminal de destino
    public var text: String?        // prompt (ask/broadcast), título (title) ou tipo de evento (event)
    public var lines: Int?          // quantidade de linhas (read) ou de eventos (events)
    public var cli: String?         // terminal | claude | codex | gemini (new)
    public var from: String?        // id do terminal que enviou (PEEP_TERMINAL_ID)
    public var detail: String?      // event: nome da ferramenta etc.
    public var cwd: String?         // new: pasta inicial (padrão: a de quem chamou)
    public var args: [String]?      // note/folder/file/portal: subcomando e argumentos
    public var mode: String?        // reservado; o app ignora (sem aprovações só liga pela UI)
    public var token: String?       // PEEP_TERMINAL_TOKEN: prova de que o pedido vem daquele terminal
    public var transcriptPath: String? // caminho do transcript JSONL reportado pelos hooks da CLI

    public init(cmd: PeepCommand, target: String? = nil, text: String? = nil,
                lines: Int? = nil, cli: String? = nil, from: String? = nil, detail: String? = nil,
                cwd: String? = nil, args: [String]? = nil, mode: String? = nil,
                transcriptPath: String? = nil) {
        self.v = peepProtocolVersion; self.cmd = cmd.rawValue; self.target = target; self.text = text
        self.lines = lines; self.cli = cli; self.from = from; self.detail = detail
        self.cwd = cwd; self.args = args; self.mode = mode; self.transcriptPath = transcriptPath
        self.token = ProcessInfo.processInfo.environment["PEEP_TERMINAL_TOKEN"]
    }

    public var command: PeepCommand? { PeepCommand(rawValue: cmd) }
}

public struct PeepTerminalInfo: Codable, Sendable {
    public var id: String
    public var title: String
    public var workspace: String
    public var cli: String
    public var running: Bool
    public var role: String?
    public var cwd: String?

    public init(id: String, title: String, workspace: String, cli: String, running: Bool,
                role: String? = nil, cwd: String? = nil) {
        self.id = id; self.title = title; self.workspace = workspace
        self.cli = cli; self.running = running; self.role = role; self.cwd = cwd
    }
}

/// Um evento observado de um agente (ver AgentEventBus no app).
public struct PeepEventInfo: Codable, Sendable {
    public var date: Date
    public var kind: String
    public var terminal: String
    public var peer: String?
    public var detail: String?

    public init(date: Date, kind: String, terminal: String, peer: String?, detail: String?) {
        self.date = date; self.kind = kind; self.terminal = terminal; self.peer = peer; self.detail = detail
    }
}

public struct PeepResponse: Codable, Sendable {
    public var v: Int?
    public var ok: Bool
    public var code: PeepErrorCode?
    public var message: String?
    public var output: String?
    public var terminals: [PeepTerminalInfo]?
    public var events: [PeepEventInfo]?

    public init(ok: Bool, code: PeepErrorCode? = nil, message: String? = nil, output: String? = nil,
                terminals: [PeepTerminalInfo]? = nil, events: [PeepEventInfo]? = nil) {
        self.v = peepProtocolVersion; self.ok = ok; self.code = code; self.message = message
        self.output = output; self.terminals = terminals; self.events = events
    }

    public static func fail(_ code: PeepErrorCode, _ message: String) -> PeepResponse {
        PeepResponse(ok: false, code: code, message: message)
    }
}

public enum PeepPaths {
    public static var supportDirectory: URL {
        // Desenvolvimento: PEEP_SUPPORT_DIR roda uma instância isolada (estado, socket e log próprios),
        // sem mexer no app que já está aberto.
        if let dir = ProcessInfo.processInfo.environment["PEEP_SUPPORT_DIR"], dir.hasPrefix("/") {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PeepTerminal", isDirectory: true)
    }
    /// Socket Unix com permissão 0600: só o seu usuário consegue falar com o app.
    public static var socketPath: String {
        supportDirectory.appendingPathComponent("peep.sock").path
    }
    /// Canal temporário por arquivos usado automaticamente quando o sandbox bloqueia o socket Unix.
    public static var mailboxDirectory: String {
        if let dir = ProcessInfo.processInfo.environment["PEEP_BRIDGE_MAILBOX"], !dir.isEmpty {
            return dir
        }
        return supportDirectory.appendingPathComponent("mailbox", isDirectory: true).path
    }
}
