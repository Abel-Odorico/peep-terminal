import Foundation
import PeepCore

// peep — mensageiro de orquestração do Peep Terminal.
// Digita prompts em outros terminais do app e lê a saída deles.

let args = Array(CommandLine.arguments.dropFirst())
let me = ProcessInfo.processInfo.environment["PEEP_TERMINAL_ID"]

func usage() -> Never {
    print("""
    peep — orquestração de agentes no Peep Terminal

    Uso:
      peep list                              lista os terminais do app
      peep ask <alvo> "<prompt>"             entrega o prompt ao agente <alvo> e confirma o recebimento
                                             (espera a CLI ficar pronta; não espera o trabalho terminar)
      peep read <alvo> [-n LINHAS]           lê as últimas linhas da saída do <alvo> (padrão 60)
      peep new [--cli claude|codex|gemini|terminal] [--title NOME] [--cwd PASTA]
                                             cria um terminal novo no mesmo workspace
      peep title "<texto>"                   renomeia o seu próprio terminal
      peep broadcast "<prompt>"              entrega o prompt a todos os outros agentes do workspace
      peep events [<alvo>] [-n N]            mostra os últimos eventos dos agentes (padrão 40)

    Time e contexto (canvas):
      peep check <alvo> [-n N]               resposta recente do colega (padrão 40 linhas)
      peep context <alvo> [-n N]             como check, com mais histórico (padrão 300)
      peep connect <alvo>                    cria um cabo entre você e o alvo (terminal ou navegador)
      peep role "Papel"                      define o seu papel (aparece no list)
      peep note read | write "texto"         lê/escreve a nota ligada a você
      peep folder list | path | read "<glob>"  pasta ligada: manifesto, caminho ou conteúdo por glob
      peep file path | read                  arquivo ligado: caminho ou conteúdo
      peep spawn "Papel" "tarefa" [--cli claude|codex|gemini] [--cwd PASTA]
                                             abre um agente, liga a você e entrega a tarefa (0 = prompt recebido)
      peep spawn-status <id>                 estado da missão criada pelo spawn
      peep task send <chave> <alvo> "<prompt>" [dep]
                                             envia tarefa idempotente (com dependência opcional)
      peep task status [chave|UUID]          lista ou mostra estado de uma tarefa
      peep task report <UUID|chave> "<texto>"  reporta conclusão de uma tarefa
      peep task accept <chave|UUID>          aceita tarefa e libera dependentes
      peep doctor                            confirma conexão e identidade deste terminal
      peep portal [<navegador>] <ação> …     dirige o navegador ligado: navigate URL · snapshot · click @e1 ·
                                             fill @e1 "txt" · type "txt" · key Enter · scroll down 400 ·
                                             wait @e3 3000 · text @e3 · html · screenshot · info
      peep skill                             imprime o guia de orquestração

    <alvo> é o id curto mostrado em `peep list` ou o título do terminal.

    Códigos de saída: 0 ok · 1 erro · 3 agente não ficou pronto · 4 shell puro (sem agente).
    "Sem confirmação" sai com 0 e um aviso: confira o terminal antes de repetir o envio.
    """)
    exit(0)
}

func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(code)
}

func call(_ req: PeepRequest) -> PeepResponse {
    do { return try PeepClient.send(req) } catch { fail("\(error)") }
}

/// Falha com o código de saída que corresponde ao erro tipado.
func check(_ r: PeepResponse) {
    guard !r.ok else {
        if r.code == .unconfirmed { FileHandle.standardError.write(Data("aviso: envio sem confirmação\n".utf8)) }
        return
    }
    switch r.code {
    case .notReady: fail(r.message ?? "agente não ficou pronto", code: 3)
    case .pureShell: fail(r.message ?? "shell puro", code: 4)
    default: fail(r.message ?? "erro")
    }
}

func option(_ name: String, in list: [String]) -> String? {
    guard let i = list.firstIndex(of: name), i + 1 < list.count else { return nil }
    return list[i + 1]
}

guard let cmd = args.first else { usage() }
let rest = Array(args.dropFirst())

switch cmd {
case "help", "-h", "--help":
    usage()

case "list":
    let r = call(PeepRequest(cmd: .list, from: me)); check(r)
    for t in r.terminals ?? [] {
        let mark = t.id == me ? "*" : " "
        let role = t.role.map { "  papel: \($0)" } ?? ""
        print("\(mark) \(t.id)  [\(t.workspace)]  \(t.title)  (\(t.cli)\(t.running ? "" : ", encerrado"))\(role)")
    }
    if me != nil { print("\n* = este terminal") }

case "ask":
    guard rest.count >= 2 else { fail("uso: peep ask <alvo> \"<prompt>\"") }
    let r = call(PeepRequest(cmd: .ask, target: rest[0], text: rest.dropFirst().joined(separator: " "), from: me))
    check(r); print(r.message ?? "enviado")

case "read":
    guard let target = rest.first else { fail("uso: peep read <alvo> [-n LINHAS]") }
    let n = option("-n", in: rest).flatMap(Int.init) ?? 60
    let r = call(PeepRequest(cmd: .read, target: target, lines: n, from: me))
    check(r); print(r.output ?? "")

case "new":
    let cwd = option("--cwd", in: rest).map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    let r = call(PeepRequest(cmd: .new, text: option("--title", in: rest), cli: option("--cli", in: rest),
                             from: me, cwd: cwd))
    check(r); print(r.message ?? "criado")

case "title":
    guard !rest.isEmpty else { fail("uso: peep title \"<texto>\"") }
    let r = call(PeepRequest(cmd: .title, text: rest.joined(separator: " "), from: me))
    check(r); print(r.message ?? "ok")

case "broadcast":
    guard !rest.isEmpty else { fail("uso: peep broadcast \"<prompt>\"") }
    let r = call(PeepRequest(cmd: .broadcast, text: rest.joined(separator: " "), from: me))
    check(r); print(r.message ?? "enviado")

case "events":
    let n = option("-n", in: rest).flatMap(Int.init) ?? 40
    let target = rest.first.flatMap { $0.hasPrefix("-") ? nil : $0 }
    let r = call(PeepRequest(cmd: .events, target: target, lines: n, from: me)); check(r)
    let fmt = DateFormatter(); fmt.dateFormat = "HH:mm:ss"
    for e in r.events ?? [] {
        let peer = e.peer.map { " → \($0)" } ?? ""
        let detail = e.detail.map { "  \($0)" } ?? ""
        print("\(fmt.string(from: e.date))  \(e.terminal)\(peer)  \(e.kind)\(detail)")
    }

case "check", "context":
    guard let target = rest.first else { fail("uso: peep \(cmd) <alvo> [-n LINHAS]") }
    let r = call(PeepRequest(cmd: PeepCommand(rawValue: cmd)!, target: target,
                             lines: option("-n", in: rest).flatMap(Int.init), from: me))
    check(r); print(r.output ?? "")

case "connect":
    guard let target = rest.first else { fail("uso: peep connect <alvo>") }
    let r = call(PeepRequest(cmd: .connect, target: target, from: me)); check(r); print(r.message ?? "ok")

case "role":
    guard !rest.isEmpty else { fail("uso: peep role \"Papel\"") }
    let r = call(PeepRequest(cmd: .role, text: rest.joined(separator: " "), from: me)); check(r); print(r.message ?? "ok")

case "note", "folder", "file":
    let r = call(PeepRequest(cmd: PeepCommand(rawValue: cmd)!, from: me, args: rest)); check(r)
    print(r.output ?? r.message ?? "")

case "skill":
    let r = call(PeepRequest(cmd: .skill, from: me)); check(r); print(r.output ?? "")

case "spawn":
    let positional = rest.enumerated().filter { i, a in
        !a.hasPrefix("--") && (i == 0 || !rest[i - 1].hasPrefix("--"))
    }.map(\.element)
    guard positional.count >= 2 else { fail("uso: peep spawn \"Papel\" \"tarefa\" [--cli claude]") }
    let r = call(PeepRequest(cmd: .spawn, text: positional[0], cli: option("--cli", in: rest), from: me,
                             cwd: option("--cwd", in: rest).map { URL(fileURLWithPath: $0).standardizedFileURL.path },
                             args: [positional.dropFirst().joined(separator: " ")]))
    check(r); print(r.message ?? "ok")

case "spawn-status":
    guard let id = rest.first else { fail("uso: peep spawn-status <id>") }
    let r = call(PeepRequest(cmd: .spawnStatus, target: id, from: me)); check(r); print(r.message ?? "")

case "task":
    guard !rest.isEmpty else { fail("uso: peep task send|status|report|accept …") }
    let r = call(PeepRequest(cmd: .task, from: me, args: rest)); check(r)
    print(r.output ?? r.message ?? "ok")

case "doctor":
    let r = call(PeepRequest(cmd: .doctor, from: me)); check(r)
    print(r.output ?? r.message ?? "ok")

case "portal":
    guard !rest.isEmpty else { fail("uso: peep portal [<navegador>] <ação> …") }
    let r = call(PeepRequest(cmd: .portal, from: me, args: rest)); check(r)
    print(r.output ?? r.message ?? "ok")

case "event":
    // Chamado pelos hooks da CLI (ver ClaudeHooks no app). Lê o JSON do hook no stdin.
    // Sempre sai com 0 e sem saída: um hook que falha não pode travar nem bloquear o agente.
    guard let kind = rest.first, me != nil else { exit(0) }
    if kind == "permission" {
        // Hook PermissionRequest: registra o pedido no app e espera a decisão do Peep Office (até ~5 min).
        // Sem app, sem resposta ou "no terminal": sai sem decidir e vale o diálogo do terminal.
        guard isatty(FileHandle.standardInput.fileDescriptor) == 0 else { exit(0) }
        let data = FileHandle.standardInput.readData(ofLength: 512 * 1024)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { exit(0) }
        let payload: [String: Any] = ["tool": obj["tool_name"] as? String ?? "ferramenta", "input": obj["tool_input"] ?? [:]]
        guard let pd = try? JSONSerialization.data(withJSONObject: payload), let detail = String(data: pd, encoding: .utf8),
              let reg = try? PeepClient.send(PeepRequest(cmd: .event, text: "permission", from: me, detail: detail)),
              reg.ok, let id = reg.message else { exit(0) }
        let deadline = Date().addingTimeInterval(320)
        while Date() < deadline {
            guard let r = try? PeepClient.send(PeepRequest(cmd: .event, text: "permission-wait", from: me, detail: id)), r.ok else { exit(0) }
            switch r.output ?? "pending" {
            case "allow":
                print(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#); exit(0)
            case "deny":
                print(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Negado pelo usuário no Peep Office."}}}"#); exit(0)
            case "pending": continue
            default: exit(0)
            }
        }
        exit(0)
    }
    var tool: String?
    var transcript: String?
    if isatty(FileHandle.standardInput.fileDescriptor) == 0 {
        let data = FileHandle.standardInput.readData(ofLength: 256 * 1024)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            tool = obj["tool_name"] as? String
            transcript = obj["transcript_path"] as? String
        }
    }
    _ = try? PeepClient.send(PeepRequest(cmd: .event, text: kind, from: me, detail: tool, transcriptPath: transcript))
    exit(0)

default:
    fail("comando desconhecido: \(cmd). Use `peep help`.")
}
