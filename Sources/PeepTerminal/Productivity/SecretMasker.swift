import Foundation

/// Mascara segredos óbvios antes de mandar texto do terminal a um provedor de IA.
/// É uma rede de proteção, não garantia: segredos curtos ou sem padrão conhecido passam.
enum SecretMasker {
    static let placeholder = "[MASCARADO]"

    // Ordem importa: padrões específicos antes do genérico.
    private static let rules: [(NSRegularExpression, String)] = [
        // chave=valor / chave: valor (mantém a chave, esconde o valor)
        (#"(?i)\b([A-Za-z0-9_-]*?(?:password|passwd|pwd|token|secret|api[_-]?key|access[_-]?key|client[_-]?secret)\s*[=:]\s*)("[^"]*"|'[^']*'|\S+)"#,
         "$1" + placeholder),
        // cabeçalho Authorization
        (#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 " + placeholder),
        // OpenAI / Anthropic e afins (sk-..., sk-ant-..., sk-proj-...)
        (#"\bsk-[A-Za-z0-9_-]{12,}"#, placeholder),
        // GitHub (ghp_, gho_, ghu_, ghs_, ghr_, github_pat_)
        (#"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"#, placeholder),
        // AWS access key id
        (#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, placeholder),
        // Slack, Google
        (#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, placeholder),
        (#"\bAIza[0-9A-Za-z_-]{30,}"#, placeholder),
        // senha em URL (scheme://user:senha@host)
        (#"(\b[a-z][a-z0-9+.-]*://[^\s:/@]+:)[^\s@/]+@"#, "$1" + placeholder + "@"),
    ].compactMap { pattern, template in
        (try? NSRegularExpression(pattern: pattern)).map { ($0, template) }
    }

    /// Tokens longos sem padrão conhecido: 32+ caracteres de [A-Za-z0-9_-] com letras e dígitos.
    private static let longToken = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+/=]{32,}"#)

    /// Devolve o texto mascarado e quantos trechos foram escondidos.
    static func mask(_ input: String) -> (String, Int) {
        var text = input
        var count = 0
        for (regex, template) in rules {
            let range = NSRange(text.startIndex..., in: text)
            let n = regex.numberOfMatches(in: text, range: range)
            guard n > 0 else { continue }
            count += n
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
        }
        // Genérico: troca de trás para frente para não deslocar os índices.
        let ns = text as NSString
        let matches = longToken.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var out = text
        for m in matches.reversed() {
            let token = ns.substring(with: m.range)
            guard looksLikeSecret(token), let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: placeholder)
            count += 1
        }
        return (out, count)
    }

    /// Evita mascarar caminhos e palavras longas: exige letras e dígitos e no máximo uma barra.
    private static func looksLikeSecret(_ s: String) -> Bool {
        let hasDigit = s.contains { $0.isNumber }
        let hasLetter = s.contains { $0.isLetter }
        let slashes = s.filter { $0 == "/" }.count
        let core = s.filter { $0.isLetter || $0.isNumber }
        return hasDigit && hasLetter && slashes <= 1 && core.count >= 28
    }
}
