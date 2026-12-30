import Foundation

public enum AntigravityState: Equatable, Sendable {
    case loading
    case notInstalled
    case ok([AntigravityGroup], fetchedAt: Date, stale: Bool)
    /// Falhou sem ter números anteriores para mostrar (deslogado, sem rede, erro ou resposta inesperada).
    case unavailable
}

/// Última leitura boa do Antigravity salva em disco (só números e datas), para sobreviver ao reinício do app.
public struct AntigravityCache: Equatable, Sendable {
    public let fetchedAt: Date
    public let groups: [AntigravityGroup]

    public init(fetchedAt: Date, groups: [AntigravityGroup]) {
        self.fetchedAt = fetchedAt
        self.groups = groups
    }

    public static var file: URL { DataPaths.root.appendingPathComponent("antigravity.json") }

    private struct StoredWindow: Codable {
        let utilization: Double
        let resetsAt: Date?
    }

    private struct StoredGroup: Codable {
        let name: String
        let models: [String]
        let session: StoredWindow?
        let weekly: StoredWindow?
    }

    private struct StoredPayload: Codable {
        let fetchedAt: Date
        let groups: [StoredGroup]
    }

    public func encoded() throws -> Data {
        let payload = StoredPayload(
            fetchedAt: fetchedAt,
            groups: groups.map { group in
                StoredGroup(
                    name: group.name,
                    models: group.models,
                    session: group.hasSession ? StoredWindow(utilization: group.usage.session.utilization,
                                                             resetsAt: group.usage.session.resetsAt) : nil,
                    weekly: group.hasWeekly ? StoredWindow(utilization: group.usage.weekly.utilization,
                                                           resetsAt: group.usage.weekly.resetsAt) : nil
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    public static func decode(_ data: Data) throws -> AntigravityCache {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(StoredPayload.self, from: data)
        let groups = payload.groups.map { item in
            let session = item.session.map { LimitWindow(utilization: $0.utilization, resetsAt: $0.resetsAt) }
                ?? LimitWindow(utilization: 0, resetsAt: nil)
            let weekly = item.weekly.map { LimitWindow(utilization: $0.utilization, resetsAt: $0.resetsAt) }
                ?? LimitWindow(utilization: 0, resetsAt: nil)
            return AntigravityGroup(
                name: item.name,
                models: item.models,
                usage: Usage(session: session, weekly: weekly),
                hasSession: item.session != nil,
                hasWeekly: item.weekly != nil
            )
        }
        return AntigravityCache(fetchedAt: payload.fetchedAt, groups: groups)
    }

    public func write(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }

    public static func load(from url: URL = file) -> AntigravityCache? {
        (try? Data(contentsOf: url)).flatMap { try? decode($0) }
    }
}

@MainActor
public final class AntigravityStore: ObservableObject {
    @Published public private(set) var state: AntigravityState
    @Published public private(set) var refreshing = false

    /// Intervalo mínimo entre execuções do `agy` (segue o mesmo ajuste do `UsageStore`).
    public var refreshInterval: TimeInterval = 150

    private let source: AntigravityUsageSource
    private let cacheURL: URL?
    private var lastAttempt: Date?
    private var inFlight: Task<Void, Never>?

    public init(source: AntigravityUsageSource, cacheURL: URL? = AntigravityCache.file) {
        self.source = source
        self.cacheURL = cacheURL
        if let cacheURL, let cached = AntigravityCache.load(from: cacheURL) {
            self.state = .ok(cached.groups, fetchedAt: cached.fetchedAt, stale: true)
        } else {
            self.state = .loading
        }
    }

    /// Atualiza as cotas do Antigravity, garantindo no máximo uma execução simultânea
    /// e respeitando o intervalo mínimo `refreshInterval`.
    public func refresh(now: Date = Date()) async {
        if let inFlight {
            await inFlight.value
            return
        }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < refreshInterval {
            return
        }
        lastAttempt = now
        let task = Task { await performRefresh(now: now) }
        inFlight = task
        await task.value
        inFlight = nil
    }

    private func performRefresh(now: Date) async {
        refreshing = true
        defer { refreshing = false }
        let source = self.source
        do {
            let groups = try await source.fetch()
            state = .ok(groups, fetchedAt: now, stale: false)
            if let cacheURL {
                try? AntigravityCache(fetchedAt: now, groups: groups).write(to: cacheURL)
            }
        } catch AntigravityError.notInstalled {
            state = .notInstalled
        } catch {
            if case .ok(let groups, let fetchedAt, _) = state {
                state = .ok(groups, fetchedAt: fetchedAt, stale: true)
            } else {
                state = .unavailable
            }
        }
    }
}
