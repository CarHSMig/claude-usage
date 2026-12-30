import Foundation

/// Um grupo de modelos do Antigravity (ex.: "Gemini Models", "Claude and GPT models")
/// com suas janelas de sessão (5 h) e semanal.
public struct AntigravityGroup: Sendable, Equatable, Identifiable {
    public let name: String
    public let models: [String]
    public let usage: Usage
    public let hasSession: Bool
    public let hasWeekly: Bool
    public var id: String { name }

    public init(name: String, models: [String], usage: Usage, hasSession: Bool = true, hasWeekly: Bool = true) {
        self.name = name
        self.models = models
        self.usage = usage
        self.hasSession = hasSession
        self.hasWeekly = hasWeekly
    }
}

public enum AntigravityError: Error, Equatable, Sendable {
    case notInstalled
    case commandFailed
    case invalidOutput
    case statusError(String)
}

private struct RawAntigravityResponse: Decodable {
    struct Command: Decodable {
        struct Payload: Decodable {
            let groups: [RawGroup]?
        }
        let name: String?
        let data: Payload?
    }

    struct RawGroup: Decodable {
        let name: String
        let description: String?
        let buckets: [RawBucket]?
    }

    struct RawBucket: Decodable {
        let window: String?
        let remaining_fraction: Double?
        let reset_time: String?
    }

    let status: String?
    let command: Command?
}

/// Lê a saída JSON de `agy usage --json` e converte cada grupo em `AntigravityGroup`.
public func parseAntigravityUsage(_ data: Data) throws -> [AntigravityGroup] {
    let raw: RawAntigravityResponse
    do {
        raw = try JSONDecoder().decode(RawAntigravityResponse.self, from: data)
    } catch {
        throw AntigravityError.invalidOutput
    }
    guard let status = raw.status else { throw AntigravityError.invalidOutput }
    guard status == "SUCCESS" else { throw AntigravityError.statusError(status) }
    guard let rawGroups = raw.command?.data?.groups else { throw AntigravityError.invalidOutput }

    return rawGroups.map { group in
        let buckets = group.buckets ?? []
        let sessionBucket = buckets.first { $0.window == "5h" }
        let weeklyBucket = buckets.first { $0.window == "weekly" }
        let session = sessionBucket.map(toLimitWindow) ?? LimitWindow(utilization: 0, resetsAt: nil)
        let weekly = weeklyBucket.map(toLimitWindow) ?? LimitWindow(utilization: 0, resetsAt: nil)
        return AntigravityGroup(
            name: group.name,
            models: parseModelsList(from: group.description),
            usage: Usage(session: session, weekly: weekly),
            hasSession: sessionBucket != nil,
            hasWeekly: weeklyBucket != nil
        )
    }
}

private func toLimitWindow(_ bucket: RawAntigravityResponse.RawBucket) -> LimitWindow {
    let remaining = min(max(bucket.remaining_fraction ?? 1, 0), 1)
    let utilization = (1 - remaining) * 100
    let resetsAt = bucket.reset_time.flatMap(parseISODate)
    return LimitWindow(utilization: utilization, resetsAt: resetsAt)
}

/// Extrai os nomes dos modelos de descrições como "Models within this group: Gemini 4 Neon, Gemini 4 Carbon".
private func parseModelsList(from description: String?) -> [String] {
    guard let description, let colon = description.firstIndex(of: ":") else { return [] }
    let tail = description[description.index(after: colon)...]
    return tail
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

/// Caminhos onde o app procura o binário `agy` (apps de GUI não herdam o PATH do shell).
public func antigravityBinarySearchPaths(home: String = NSHomeDirectory()) -> [String] {
    [
        home + "/.local/bin/agy",
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy",
    ]
}

/// Devolve o primeiro caminho executável da lista, ou `nil` se nenhum existir.
public func findAntigravityBinary(
    paths: [String] = antigravityBinarySearchPaths(),
    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
) -> String? {
    paths.first(where: isExecutable)
}

/// De onde vêm as cotas do Antigravity; trocado por um fake nos testes.
public protocol AntigravityUsageSource: Sendable {
    func fetch() async throws -> [AntigravityGroup]
}

/// Fonte real: localiza o `agy` e executa `agy usage --json` fora da thread principal.
public struct LiveAntigravityUsageSource: AntigravityUsageSource {
    private let findBinary: @Sendable () -> String?
    private let run: @Sendable (String, [String], TimeInterval) async -> Data?
    private let timeout: TimeInterval

    public init(timeout: TimeInterval = 30) {
        self.findBinary = { findAntigravityBinary() }
        self.run = { path, args, timeout in
            await runProcess(path, args, timeout: timeout)
        }
        self.timeout = timeout
    }

    init(
        findBinary: @escaping @Sendable () -> String?,
        run: @escaping @Sendable (String, [String], TimeInterval) async -> Data?,
        timeout: TimeInterval = 30
    ) {
        self.findBinary = findBinary
        self.run = run
        self.timeout = timeout
    }

    public func fetch() async throws -> [AntigravityGroup] {
        guard let binary = findBinary() else { throw AntigravityError.notInstalled }
        guard let data = await run(binary, ["usage", "--json"], timeout) else {
            throw AntigravityError.commandFailed
        }
        return try parseAntigravityUsage(data)
    }
}
