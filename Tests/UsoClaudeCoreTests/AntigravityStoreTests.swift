import Foundation
import Testing
@testable import UsoClaudeCore

private let sampleGroups = [
    AntigravityGroup(
        name: "Gemini Models",
        models: ["Gemini 4 Neon", "Gemini 4 Carbon"],
        usage: Usage(
            session: LimitWindow(utilization: 15, resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
            weekly: LimitWindow(utilization: 73.5, resetsAt: Date(timeIntervalSince1970: 1_800_500_000))
        )
    ),
    AntigravityGroup(
        name: "Claude and GPT models",
        models: ["Claude Opus 5.5", "Claude Sonnet 5.5"],
        usage: Usage(
            session: LimitWindow(utilization: 0, resetsAt: nil),
            weekly: LimitWindow(utilization: 50, resetsAt: Date(timeIntervalSince1970: 1_800_510_000))
        ),
        hasSession: true,
        hasWeekly: true
    ),
]

private actor FakeAntigravitySource: AntigravityUsageSource {
    var results: [Result<[AntigravityGroup], Error>]
    var fetchCount = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var startedGate: CheckedContinuation<Void, Never>?
    let pauseFirstFetch: Bool

    init(results: [Result<[AntigravityGroup], Error>], pauseFirstFetch: Bool = false) {
        self.results = results
        self.pauseFirstFetch = pauseFirstFetch
    }

    func fetch() async throws -> [AntigravityGroup] {
        fetchCount += 1
        let call = fetchCount
        if pauseFirstFetch, call == 1 {
            startedGate?.resume()
            startedGate = nil
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                gate = c
            }
        }
        let next = results.removeFirst()
        return try next.get()
    }

    func waitUntilStarted() async {
        if fetchCount >= 1 { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            startedGate = c
        }
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}

@Suite("AntigravityStore")
struct AntigravityStoreTests {
    @MainActor @Test func startsLoadingAndUpdatesOnSuccess() async {
        let source = FakeAntigravitySource(results: [.success(sampleGroups)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        #expect(store.state == .loading)

        let t = Date(timeIntervalSince1970: 1_800_000_000)
        await store.refresh(now: t)
        #expect(store.state == .ok(sampleGroups, fetchedAt: t, stale: false))
        #expect(store.refreshing == false)
    }

    @MainActor @Test func failureWithoutPreviousDataIsUnavailable() async {
        let source = FakeAntigravitySource(results: [.failure(AntigravityError.commandFailed)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        await store.refresh(now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(store.state == .unavailable)
    }

    @MainActor @Test func failureWithPreviousDataKeepsGroupsAsStale() async {
        let source = FakeAntigravitySource(results: [.success(sampleGroups), .failure(AntigravityError.commandFailed)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        let t1 = Date(timeIntervalSince1970: 1_800_000_000)
        let t2 = t1.addingTimeInterval(200)

        await store.refresh(now: t1)
        await store.refresh(now: t2)
        #expect(store.state == .ok(sampleGroups, fetchedAt: t1, stale: true))
    }

    @MainActor @Test func notInstalledErrorSetsNotInstalledState() async {
        let source = FakeAntigravitySource(results: [.failure(AntigravityError.notInstalled)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        await store.refresh(now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(store.state == .notInstalled)
    }

    @MainActor @Test func notInstalledOverridesPreviousReading() async {
        let source = FakeAntigravitySource(results: [.success(sampleGroups), .failure(AntigravityError.notInstalled)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        await store.refresh(now: t)
        await store.refresh(now: t.addingTimeInterval(200))
        #expect(store.state == .notInstalled)
    }

    @MainActor @Test func respectsRefreshIntervalThrottle() async {
        let source = FakeAntigravitySource(results: [.success(sampleGroups), .success(sampleGroups)])
        let store = AntigravityStore(source: source, cacheURL: nil)
        store.refreshInterval = 150
        let t = Date(timeIntervalSince1970: 1_800_000_000)

        await store.refresh(now: t)
        await store.refresh(now: t.addingTimeInterval(60))
        #expect(await source.fetchCount == 1)

        await store.refresh(now: t.addingTimeInterval(150))
        #expect(await source.fetchCount == 2)
    }

    @MainActor @Test func preventsConcurrentExecutions() async {
        let source = FakeAntigravitySource(results: [.success(sampleGroups), .success(sampleGroups)], pauseFirstFetch: true)
        let store = AntigravityStore(source: source, cacheURL: nil)
        let t = Date(timeIntervalSince1970: 1_800_000_000)

        let first = Task { await store.refresh(now: t) }
        await source.waitUntilStarted()
        #expect(store.refreshing == true)

        // Segunda chamada concorrente deve esperar a primeira sem disparar outra execução.
        let second = Task { await store.refresh(now: t.addingTimeInterval(300)) }
        await Task.yield()
        #expect(await source.fetchCount == 1)

        await source.release()
        await first.value
        await second.value
        #expect(await source.fetchCount == 1)
        #expect(store.refreshing == false)
        #expect(store.state == .ok(sampleGroups, fetchedAt: t, stale: false))
    }

    @MainActor @Test func persistsLastGoodReadingToDiskAndRestoresAsStale() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("antigravity-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cacheURL = dir.appendingPathComponent("antigravity.json")

        let t1 = Date(timeIntervalSince1970: 1_800_000_000)
        let missingWindowGroups = [
            AntigravityGroup(
                name: "Weekly Only",
                models: ["Gemini 4 Neon"],
                usage: Usage(
                    session: LimitWindow(utilization: 0, resetsAt: nil),
                    weekly: LimitWindow(utilization: 42, resetsAt: Date(timeIntervalSince1970: 1_800_500_000))
                ),
                hasSession: false,
                hasWeekly: true
            )
        ]

        let source1 = FakeAntigravitySource(results: [.success(missingWindowGroups)])
        let store1 = AntigravityStore(source: source1, cacheURL: cacheURL)
        await store1.refresh(now: t1)
        #expect(FileManager.default.fileExists(atPath: cacheURL.path))

        // Novo store (simulando reinício do app) já começa com os dados do disco marcados como desatualizados.
        let source2 = FakeAntigravitySource(results: [.failure(AntigravityError.commandFailed)])
        let store2 = AntigravityStore(source: source2, cacheURL: cacheURL)
        #expect(store2.state == .ok(missingWindowGroups, fetchedAt: t1, stale: true))

        // Mesmo se a primeira atualização pós-reinício falhar, os números do cache permanecem.
        await store2.refresh(now: t1.addingTimeInterval(300))
        #expect(store2.state == .ok(missingWindowGroups, fetchedAt: t1, stale: true))
    }

    @MainActor @Test func ignoresCorruptCacheFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("antigravity-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cacheURL = dir.appendingPathComponent("antigravity.json")
        try Data("invalid".utf8).write(to: cacheURL)

        let store = AntigravityStore(source: FakeAntigravitySource(results: []), cacheURL: cacheURL)
        #expect(store.state == .loading)
    }

    @MainActor @Test func usageStoreOnFullRefreshTriggersOnlyOnFullCycles() async {
        struct EmptyUsageSource: UsageSource {
            func credential(for account: Account) async -> Credential? { nil }
            func fetch(token: String) async throws -> Usage {
                Usage(session: LimitWindow(utilization: 0, resetsAt: nil),
                      weekly: LimitWindow(utilization: 0, resetsAt: nil))
            }
        }
        let accounts = [Account(label: "a", directory: "/tmp/a"), Account(label: "b", directory: "/tmp/b")]
        let usageStore = UsageStore(accounts: accounts, source: EmptyUsageSource())
        var triggers: [Date] = []
        usageStore.onFullRefresh = { triggers.append($0) }

        let t1 = Date(timeIntervalSince1970: 1_800_000_000)
        await usageStore.refreshIfIdle(account: "a", now: t1)
        #expect(triggers.isEmpty)

        await usageStore.refresh(now: t1)
        #expect(triggers == [t1])
    }
}
