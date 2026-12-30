import Foundation

public enum NoteRefinerError: Error, Equatable, Sendable {
    case noKey
    case unauthorized
    case rateLimited
    case http(Int, String?)
    case network(String)
    case refused
    case empty

    /// Mensagem curta para a interface.
    public var message: String {
        switch self {
        case .noKey: "Cadastre a chave da API do Claude em Ajustes › Claude API."
        case .unauthorized: "A chave da API do Claude foi recusada. Confira em Ajustes › Claude API."
        case .rateLimited: "Limite de pedidos da API atingido. Tente de novo em instantes."
        case .http(let code, let detail): "A API do Claude respondeu \(code)" + (detail.map { ": \($0)" } ?? ".")
        case .network(let detail): "Sem conexão com a API do Claude (\(detail))."
        case .refused: "O modelo recusou ajustar esse trecho."
        case .empty: "O modelo não devolveu nenhuma linha."
        }
    }
}

/// Reescreve linhas da nota com o Claude Haiku: mesmo conteúdo, escrita clara e padronizada.
public struct NoteRefiner: Sendable {
    public static let model = "claude-haiku-5-5"

    private let key: @Sendable () -> String?
    private let session: URLSession
    private let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    public init(key: @escaping @Sendable () -> String?, session: URLSession = .shared) {
        self.key = key
        self.session = session
    }

    public var hasKey: Bool { !(key() ?? "").isEmpty }

    public func refine(_ lines: [NoteLine]) async throws -> [NoteLine] {
        guard let key = key(), !key.isEmpty else { throw NoteRefinerError.noKey }
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: Self.requestBody(lines))

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            throw NoteRefinerError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        switch status {
        case 200: break
        case 401, 403: throw NoteRefinerError.unauthorized
        case 429: throw NoteRefinerError.rateLimited
        default:
            let detail = (json?["error"] as? [String: Any])?["message"] as? String
            throw NoteRefinerError.http(status, detail)
        }
        if json?["stop_reason"] as? String == "refusal" { throw NoteRefinerError.refused }
        let text = (json?["content"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        let result = Self.parse(text)
        guard !result.isEmpty else { throw NoteRefinerError.empty }
        return result
    }

    // MARK: Pedido e resposta (puros, testáveis)

    static let systemPrompt = """
    Você padroniza anotações rápidas do checklist de trabalho de um desenvolvedor. As linhas foram \
    digitadas às pressas, com abreviações, erros de digitação e frases soltas. Reescreva-as para que \
    fiquem claras e coesas, prontas para serem passadas a um assistente de IA como contexto.

    Regras:
    - Mantenha o significado. Não invente informação, prazos ou tarefas que não estejam no texto.
    - Corrija ortografia, acentuação e abreviações óbvias; escreva em português do Brasil.
    - Cada tarefa é uma frase curta e direta que começa com um verbo no infinitivo (ex.: "Revisar o PR 5735").
    - Preserve exatamente #tags, números de PR e de issue, nomes de pessoas e projetos, caminhos, comandos e código.
    - Se uma linha tiver várias tarefas distintas, divida em várias linhas. Não junte tarefas diferentes.
    - Mantenha a ordem e o estado de cada tarefa ([x] concluída, [ ] pendente).
    - Detalhes ou contexto que não são uma ação viram observação.

    Formato da resposta: apenas as linhas, uma por linha, sem comentários, sem cercas de código e sem \
    outro Markdown:
    [ ] tarefa pendente
    [x] tarefa concluída
    Título da seção:
    - observação
    """

    /// As linhas no formato que o modelo lê e devolve.
    static func encode(_ lines: [NoteLine]) -> String {
        lines.compactMap { line in
            let text = line.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return noteLineKind(text) == .item ? "[\(line.done ? "x" : " ")] \(text)" : text
        }.joined(separator: "\n")
    }

    static func requestBody(_ lines: [NoteLine]) -> [String: Any] {
        [
            "model": model,
            "max_tokens": 4096,
            // Tarefa simples: esforço baixo responde rápido e gasta pouco.
            "output_config": ["effort": "low"],
            "system": systemPrompt,
            "messages": [["role": "user", "content": "Padronize estas linhas:\n\n" + encode(lines)]],
        ]
    }

    static func parse(_ text: String) -> [NoteLine] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("```") else { return nil }
            // Tolera o modelo escrever checklist em Markdown ("- [ ] ...").
            if line.hasPrefix("- ["), line.count >= 5 { line.removeFirst(2) }
            let lower = line.lowercased()
            if lower.hasPrefix("[x]") || lower.hasPrefix("[ ]") {
                let body = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                return body.isEmpty ? nil : NoteLine(text: body, done: lower.hasPrefix("[x]"))
            }
            return NoteLine(text: line)
        }
    }
}
