import Foundation

enum AIError: LocalizedError {
    case missingKey(String)
    case http(Int, String)
    case badData
    var errorDescription: String? {
        switch self {
        case .missingKey(let what): return "Configure a chave de \(what) em Ajustes → IA (as chaves ficam no Keychain)."
        case .http(let code, let body): return "O provedor respondeu \(code): \(body.prefix(300))"
        case .badData: return "Resposta inesperada do provedor."
        }
    }
}

struct ChatMessage: Identifiable, Hashable {
    enum Role: String { case system, user, assistant }
    let id = UUID()
    var role: Role
    var content: String
}

/// Cliente BYOK para qualquer API compatível com OpenAI (OpenAI, Groq, OpenRouter, Ollama, etc.).
/// As chaves vêm do Keychain; nada é enviado a servidores do Peep Terminal (eles não existem).
struct AIClient {
    let settings: AppSettings

    static let aiKeyAccount = "ai.key"
    static let whisperKeyAccount = "whisper.key"

    private func request(_ base: String, _ path: String, key: String) -> URLRequest {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        var req = URLRequest(url: URL(string: trimmed + path)!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 120
        return req
    }

    private func perform(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    // MARK: Chat
    func chat(_ messages: [ChatMessage]) async throws -> String {
        guard let key = Keychain.get(account: Self.aiKeyAccount), !key.isEmpty else { throw AIError.missingKey("IA") }
        var req = request(settings.aiBaseURL, "/chat/completions", key: key)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": settings.aiModel,
            "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await perform(req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let text = msg["content"] as? String else { throw AIError.badData }
        return text
    }

    // MARK: Imagens
    func image(prompt: String, size: String) async throws -> Data {
        guard let key = Keychain.get(account: Self.aiKeyAccount), !key.isEmpty else { throw AIError.missingKey("IA") }
        var req = request(settings.aiBaseURL, "/images/generations", key: key)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["model": settings.imageModel, "prompt": prompt, "size": size, "n": 1]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await perform(req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]], let first = arr.first else { throw AIError.badData }
        if let b64 = first["b64_json"] as? String, let d = Data(base64Encoded: b64) { return d }
        if let u = first["url"] as? String, let url = URL(string: u) {
            return try await URLSession.shared.data(from: url).0
        }
        throw AIError.badData
    }

    // MARK: Transcrição (Whisper)
    func transcribe(fileURL: URL) async throws -> String {
        guard let key = Keychain.get(account: Self.whisperKeyAccount), !key.isEmpty else { throw AIError.missingKey("voz (Whisper)") }
        var req = request(settings.whisperURL, "/audio/transcriptions", key: key)
        let boundary = "peep-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("model", settings.whisperModel)
        field("language", "pt")
        field("response_format", "json")
        let fileData = try Data(contentsOf: fileURL)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileURL.lastPathComponent)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        let data = try await perform(req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["text"] as? String else { throw AIError.badData }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
