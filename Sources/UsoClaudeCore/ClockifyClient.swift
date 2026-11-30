import Foundation

public enum ClockifyError: Error, Equatable, Sendable {
    case noKey
    case unauthorized
    case rateLimited(until: Date?)
    case budgetExhausted(freeAt: Date?)
    case http(Int)
    case network(String)
    case decoding
}

/// O que o app usa da API do Clockify (atrás de um protocolo, para testar a regra sem rede).
public protocol ClockifyAPI: Sendable {
    func user(priority: RequestPriority) async throws -> CKUser
    func workspaces(priority: RequestPriority) async throws -> [CKWorkspace]
    func projects(workspace: String, priority: RequestPriority) async throws -> [CKProject]
    func tags(workspace: String, priority: RequestPriority) async throws -> [CKTag]
    func tasks(workspace: String, project: String, priority: RequestPriority) async throws -> [CKTask]
    func createTask(workspace: String, project: String, name: String, priority: RequestPriority) async throws -> CKTask
    func entries(workspace: String, user: String, from: Date, to: Date, priority: RequestPriority) async throws -> [CKTimeEntry]
    func running(workspace: String, user: String, priority: RequestPriority) async throws -> CKTimeEntry?
    func create(workspace: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry
    func update(workspace: String, id: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry
    func delete(workspace: String, id: String, priority: RequestPriority) async throws
}

/// Guarda o orçamento de pedidos e o persiste a cada mudança.
public actor BudgetGate {
    private var budget: RequestBudget
    private let persist: @Sendable (RequestBudget) -> Void

    public init(budget: RequestBudget, persist: @escaping @Sendable (RequestBudget) -> Void) {
        self.budget = budget
        self.persist = persist
    }

    public var snapshot: RequestBudget { budget }

    public func spend(_ priority: RequestPriority, now: Date) throws {
        guard budget.allows(priority, now: now) else {
            throw ClockifyError.budgetExhausted(freeAt: budget.freeAt(now: now) ?? budget.blockedUntil)
        }
        budget.record(now: now)
        persist(budget)
    }

    /// O pedido não chegou ao Clockify (sem rede): não conta no limite.
    public func refund() {
        budget.refundLast()
        persist(budget)
    }

    public func rateLimited(now: Date) -> Date? {
        budget.rateLimited(now: now)
        persist(budget)
        return budget.blockedUntil
    }
}

public final class ClockifyClient: ClockifyAPI {
    private let key: @Sendable () -> String?
    private let session: URLSession
    private let budget: BudgetGate
    private let now: @Sendable () -> Date
    private let base = URL(string: "https://api.clockify.me/api/v1")!

    public init(key: @escaping @Sendable () -> String?, session: URLSession = .shared, budget: BudgetGate,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.key = key
        self.session = session
        self.budget = budget
        self.now = now
    }

    public func user(priority: RequestPriority) async throws -> CKUser {
        try await send("GET", "user", priority: priority)
    }

    public func workspaces(priority: RequestPriority) async throws -> [CKWorkspace] {
        try await send("GET", "workspaces", priority: priority)
    }

    public func projects(workspace: String, priority: RequestPriority) async throws -> [CKProject] {
        try await send("GET", "workspaces/\(workspace)/projects", query: ["archived": "false", "page-size": "200"], priority: priority)
    }

    public func tags(workspace: String, priority: RequestPriority) async throws -> [CKTag] {
        try await send("GET", "workspaces/\(workspace)/tags", query: ["page-size": "200"], priority: priority)
    }

    public func tasks(workspace: String, project: String, priority: RequestPriority) async throws -> [CKTask] {
        try await send("GET", "workspaces/\(workspace)/projects/\(project)/tasks", query: ["page-size": "200"], priority: priority)
    }

    public func createTask(workspace: String, project: String, name: String, priority: RequestPriority) async throws -> CKTask {
        try await send("POST", "workspaces/\(workspace)/projects/\(project)/tasks", body: ["name": name], priority: priority)
    }

    public func entries(workspace: String, user: String, from: Date, to: Date, priority: RequestPriority) async throws -> [CKTimeEntry] {
        try await send("GET", "workspaces/\(workspace)/user/\(user)/time-entries",
                       query: ["start": ClockifyCoding.format(from), "end": ClockifyCoding.format(to), "page-size": "200"],
                       priority: priority)
    }

    public func running(workspace: String, user: String, priority: RequestPriority) async throws -> CKTimeEntry? {
        let list: [CKTimeEntry] = try await send("GET", "workspaces/\(workspace)/user/\(user)/time-entries",
                                                 query: ["in-progress": "true"], priority: priority)
        return list.first
    }

    public func create(workspace: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        try await send("POST", "workspaces/\(workspace)/time-entries", body: draft, priority: priority)
    }

    public func update(workspace: String, id: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        try await send("PUT", "workspaces/\(workspace)/time-entries/\(id)", body: draft, priority: priority)
    }

    public func delete(workspace: String, id: String, priority: RequestPriority) async throws {
        _ = try await raw("DELETE", "workspaces/\(workspace)/time-entries/\(id)", query: [:], body: nil, priority: priority)
    }

    // MARK: Transporte

    private struct Empty: Encodable {}

    private func send<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:],
                                    priority: RequestPriority) async throws -> T {
        try await send(method, path, query: query, body: Empty?.none, priority: priority)
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, query: [String: String] = [:],
                                                  body: B?, priority: RequestPriority) async throws -> T {
        let data = try body.map { try ClockifyCoding.encoder().encode($0) }
        let response = try await raw(method, path, query: query, body: data, priority: priority)
        do { return try ClockifyCoding.decoder().decode(T.self, from: response) } catch { throw ClockifyError.decoding }
    }

    private func raw(_ method: String, _ path: String, query: [String: String], body: Data?,
                     priority: RequestPriority) async throws -> Data {
        guard let key = key(), !key.isEmpty else { throw ClockifyError.noKey }
        try await budget.spend(priority, now: now())
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "X-Api-Key")
        request.timeoutInterval = 20
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) } catch {
            await budget.refund()
            throw ClockifyError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401, 403: throw ClockifyError.unauthorized
        case 429: throw ClockifyError.rateLimited(until: await budget.rateLimited(now: now()))
        default: throw ClockifyError.http(status)
        }
    }
}
