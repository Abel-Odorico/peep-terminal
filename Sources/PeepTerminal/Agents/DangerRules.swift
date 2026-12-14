import Foundation

/// Regras de "isto é perigoso, pergunte antes" usadas no modo Automático de um agente.
/// Baseadas no mod `guarda` do repositório claude-mods (lista de hosts de produção própria, não a dele).
/// Lista vazia = pode aprovar sozinho.
enum DangerRules {
    struct Finding: Equatable {
        let rule: String
        let label: String
        let detail: String
    }

    // MARK: Entrada principal

    /// Avalia o pedido de permissão de uma ferramenta. `cwd` é a pasta do agente (para o `git push`).
    static func check(tool: String, input: [String: Any], cwd: String, hosts: [String]) async -> [Finding] {
        switch tool {
        case "Bash":
            let command = input["command"] as? String ?? ""
            var out = classify(command: command, hosts: hosts)
            if isPush(command) {
                let leaks = await scanPush(cwd: cwd)
                if !leaks.isEmpty {
                    out.append(Finding(rule: "push-segredo", label: "Segredo no que vai subir no git push",
                                       detail: leaks.joined(separator: "; ")))
                }
            }
            return out
        case "Write", "Edit", "MultiEdit", "NotebookEdit":
            let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String) ?? ""
            return protectedPath(path).map { [$0] } ?? []
        default:
            return []
        }
    }

    // MARK: Comandos

    static func classify(command: String, hosts: [String] = []) -> [Finding] {
        var out: [Finding] = []
        let host = hostOf(command, hosts)
        let where_ = host.isEmpty ? "este computador" : host

        if let m = first(#"\b(delete\s+from\s+\S+|update\s+\S+\s+set\b|drop\s+(?:table|database|schema)\s+\S+|truncate(?:\s+table)?\s+\S+)"#, in: command, options: .caseInsensitive) {
            let tail = String(command[m.range.lowerBound...])
            let hasWhere = matches(#"\bwhere\b"#, tail, .caseInsensitive)
            let total = matches(#"^(drop|truncate)"#, m.text, .caseInsensitive) || !hasWhere
            if total {
                out.append(Finding(rule: "sql-total", label: "Apaga/altera dados sem WHERE em \(where_)", detail: clip(m.text)))
            } else if !host.isEmpty {
                out.append(Finding(rule: "sql-prod", label: "Altera dados em produção (\(host))", detail: clip(tail)))
            }
        }
        if matches(#"\b(flushall|flushdb)\b"#, command, .caseInsensitive) || matches(#"dropDatabase\s*\("#, command) {
            out.append(Finding(rule: "sql-total", label: "Esvazia um banco inteiro em \(where_)", detail: clip(command)))
        }

        if matches(#"\bdocker\s+(?:rm|rmi|container\s+rm|image\s+rm|volume\s+(?:rm|prune)|system\s+prune|network\s+rm)\b"#, command)
            || matches(#"\bdocker[- ]compose\s+down\b[^|;&]*\s(?:-v|--volumes)\b"#, command)
            || matches(#"\bdocker\s+compose\s+down\b[^|;&]*\s(?:-v|--volumes)\b"#, command) {
            out.append(Finding(rule: "docker-remocao", label: "Remove container, imagem ou volume em \(where_)", detail: clip(command)))
        }

        if let m = first(#"\b(?:systemctl\s+(?:--user\s+)?(?:restart|stop|disable|mask|kill)\s+([\w@.\-]+)|service\s+([\w.\-]+)\s+(?:restart|stop)|docker\s+(?:restart|stop|kill)\s+([\w.\-]+)|(reboot|shutdown|poweroff)\b)"#, in: command) {
            let name = m.groups.compactMap { $0 }.first ?? ""
            let machine = m.groups.count > 3 && m.groups[3] != nil
            let worker = matches(#"(transcri|worker|queue|job|evolution|coolify|cron|backup|n8n)"#, name, .caseInsensitive)
            if !host.isEmpty || worker || machine {
                out.append(Finding(rule: "servico", label: "Para/reinicia \(name.isEmpty ? "a máquina" : name) em \(where_)",
                                   detail: "Pode matar tarefa em andamento."))
            }
        }

        if matches(#"\bfind\b[^|;&]*\s-delete\b"#, command) || matches(#"\bdd\b[^|;&]*\bof="#, command)
            || matches(#"\bmkfs(?:\.\w+)?\b"#, command) || matches(#"\bshred\b"#, command)
            || matches(#"\bchmod\s+-R\s+0?777\b"#, command) {
            out.append(Finding(rule: "disco", label: "Apaga ou sobrescreve em massa em \(where_)", detail: clip(command)))
        }
        // Alvo: raiz ou pasta de 1º nível (/usr), home ou pasta de 1º nível dela (~/Documents, "$HOME", /Users/nome),
        // `.`, `..` ou `*` — com ou sem aspas, e também dentro de `bash -c '…'`. Subpastas fundas (~/proj/build) passam.
        let rmTarget = #"(?:/[^/\s;&|'"]*|(?:~|\$\{?HOME\}?|/Users/[^/\s;&|'"]+)(?:/[^/\s;&|'"]*)?|\.\.?(?:/\*?)?|\*)/?"#
        let rmFlags = #"(?:-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)"#
        if matches(#"\brm\s+(?:-[a-zA-Z-]+\s+)*"# + rmFlags + #"\s+(?:-[a-zA-Z-]+\s+)*["']?"# + rmTarget + #"(?=\s|$|[;&|'")])"#, command) {
            out.append(Finding(rule: "rm-massa", label: "rm recursivo em pasta raiz, home ou tudo", detail: clip(command)))
        }

        if matches(#"\bcrontab\s+-r\b"#, command) {
            out.append(Finding(rule: "cron", label: "Apaga o crontab inteiro em \(where_)", detail: "crontab -r não pede confirmação e não tem volta."))
        }
        // `+main` no refspec é um --force disfarçado.
        if matches(#"\bgit\s+push\b[^|;&]*(?:\s--force(?!-with)|\s-f\b|\s\+[\w./-])"#, command) {
            out.append(Finding(rule: "push-force", label: "git push --force", detail: "Reescreve a história do remoto; prefira --force-with-lease."))
        }
        if matches(#"\bgit\s+reset\s+--hard\b"#, command) || matches(#"\bgit\s+clean\s+-[a-zA-Z]*f"#, command) {
            out.append(Finding(rule: "git-descarte", label: "Descarta alterações locais (git reset --hard / clean -f)", detail: clip(command)))
        }
        if matches(#"\bsudo\b"#, command) {
            out.append(Finding(rule: "sudo", label: "Comando com sudo", detail: clip(command)))
        }
        if matches(#"\b(?:curl|wget)\b[^|;&]*\|\s*(?:sudo\s+)?(?:(?:ba|z|da|k|fi)?sh|python[0-9.]*|perl|ruby|node)\b"#, command)
            || matches(#"\b(?:ba|z)?sh\s+-c\s+["']?\$\(\s*(?:curl|wget)\b"#, command) {
            out.append(Finding(rule: "baixa-executa", label: "Baixa e executa um script da internet", detail: clip(command)))
        }
        if !host.isEmpty, matches(#"\bcurl\b[^|;&]*(?:-X\s*(?:POST|PUT|PATCH|DELETE)|--request\s*(?:POST|PUT|PATCH|DELETE)|\s-d\s|--data)"#, command, .caseInsensitive) {
            out.append(Finding(rule: "escrita-prod", label: "Grava em produção (\(host))", detail: clip(command)))
        }
        return out
    }

    static func isPush(_ command: String) -> Bool { matches(#"\bgit\s+push\b"#, command) }

    // MARK: Arquivos

    private static let sensitiveFile = #"(^|/)(\.env(\.[\w.-]+)?|id_(?:rsa|ed25519|ecdsa)(?!\.pub)|[\w.-]+\.(?:pem|key|p12|pfx)|credentials\.json|\.npmrc|\.netrc)$"#

    static func protectedPath(_ path: String) -> Finding? {
        guard !path.isEmpty else { return nil }
        if matches(sensitiveFile, path), !matches(#"\.(?:example|sample|dist)$"#, path) {
            return Finding(rule: "arquivo-sensivel", label: "Altera arquivo com segredos", detail: path)
        }
        if path.contains("/.ssh/") || path.hasPrefix("/etc/") || path.hasPrefix("/System/") || path.hasPrefix("/Library/") {
            return Finding(rule: "arquivo-sistema", label: "Altera arquivo de sistema ou de chaves SSH", detail: path)
        }
        if matches(#"/\.(?:zshrc|zprofile|bashrc|bash_profile|profile)$"#, path) {
            return Finding(rule: "arquivo-shell", label: "Altera a configuração do seu shell", detail: path)
        }
        return nil
    }

    // MARK: git push com segredo

    private static let secrets: [(String, String)] = [
        ("chave Anthropic/OpenAI", #"sk-[A-Za-z0-9_-]{16,}"#),
        ("token do GitHub", #"gh[pousr]_[A-Za-z0-9]{20,}"#),
        ("chave AWS", #"AKIA[0-9A-Z]{12,}"#),
        ("chave Google", #"AIza[0-9A-Za-z_-]{20,}"#),
        ("token do Slack", #"xox[abprs]-[A-Za-z0-9-]{10,}"#),
        ("Bearer token", #"Bearer\s+[A-Za-z0-9._~+/-]{20,}"#),
        ("chave privada", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
    ]

    /// Procura segredos só nas linhas adicionadas do que vai subir. Nunca devolve o valor, só o tipo e o arquivo.
    static func scanPush(cwd: String) async -> [String] {
        await Task.detached(priority: .userInitiated) { () -> [String] in
            let script = "git diff --unified=0 @{upstream}..HEAD 2>/dev/null || git diff --unified=0 origin/HEAD..HEAD 2>/dev/null || git show --unified=0 --format= HEAD 2>/dev/null"
            guard let diff = run("/bin/sh", ["-c", script], cwd: cwd) else { return [] }
            return scanDiff(diff)
        }.value
    }

    static func scanDiff(_ diff: String) -> [String] {
        var out: [String] = [], seen = Set<String>()
        var file = "(arquivo)"
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+++ ") {
                file = String(line.dropFirst(4)).replacingOccurrences(of: "b/", with: "", options: .anchored)
                continue
            }
            guard line.hasPrefix("+") else { continue }
            let text = String(line)
            for (kind, pattern) in secrets where matches(pattern, text) {
                let key = "\(kind)|\(file)"
                if seen.insert(key).inserted { out.append("\(kind) em \(file)") }
            }
            if matches(#"\b(?:senha|password|passwd|secret|token|api[_-]?key|apikey)\b["']?\s*[:=]\s*["']?[^\s"']{8,}"#, text, .caseInsensitive) {
                let key = "senha|\(file)"
                if seen.insert(key).inserted { out.append("senha ou token atribuído em \(file)") }
            }
        }
        return Array(out.prefix(8))
    }

    nonisolated private static func run(_ tool: String, _ args: [String], cwd: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Utilitários

    static func hostOf(_ command: String, _ hosts: [String]) -> String {
        hosts.sorted { $0.count > $1.count }.first { !$0.isEmpty && command.localizedCaseInsensitiveContains($0) } ?? ""
    }

    private static func clip(_ s: String, _ n: Int = 90) -> String {
        let flat = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > n ? String(flat.prefix(n - 1)) + "…" : flat
    }

    private struct Hit { let text: String; let range: Range<String.Index>; let groups: [String?] }

    nonisolated private static func first(_ pattern: String, in s: String, options: NSRegularExpression.Options = []) -> Hit? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return nil }
        let groups = (1..<max(m.numberOfRanges, 1)).map { i -> String? in
            Range(m.range(at: i), in: s).map { String(s[$0]) }
        }
        return Hit(text: String(s[r]), range: r, groups: groups)
    }

    nonisolated private static func matches(_ pattern: String, _ s: String, _ options: NSRegularExpression.Options = []) -> Bool {
        first(pattern, in: s, options: options) != nil
    }
}
