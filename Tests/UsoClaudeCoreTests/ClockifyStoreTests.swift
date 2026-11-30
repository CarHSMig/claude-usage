import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    c.firstWeekday = 2
    return c
}()
private func t(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: h, minute: m))! }

/// Clockify em memória.
final class FakeClockifyAPI: ClockifyAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: CKTimeEntry] = [:]
    private var counter = 0
    private(set) var calls: [String] = []
    /// Erro a lançar por nome de método (consumido uma vez).
    var failNext: [String: ClockifyError] = [:]

    var entriesList: [CKTimeEntry] { lock.withLock { store.values.sorted { $0.timeInterval.start < $1.timeInterval.start } } }
    func count(_ name: String) -> Int { lock.withLock { calls.filter { $0 == name }.count } }
    func put(_ e: CKTimeEntry) { lock.withLock { store[e.id] = e } }
    func remove(_ id: String) { _ = lock.withLock { store.removeValue(forKey: id) } }

    private func enter(_ name: String) throws {
        try lock.withLock {
            calls.append(name)
            if let error = failNext.removeValue(forKey: name) { throw error }
        }
    }

    func user(priority: RequestPriority) async throws -> CKUser { try enter("user"); return CKUser(id: "u", name: "Carlos", activeWorkspace: "w") }
    func workspaces(priority: RequestPriority) async throws -> [CKWorkspace] { try enter("workspaces"); return [CKWorkspace(id: "w", name: "Proteo")] }
    func projects(workspace: String, priority: RequestPriority) async throws -> [CKProject] { try enter("projects"); return [CKProject(id: "p1", name: "Proteo")] }
    func tags(workspace: String, priority: RequestPriority) async throws -> [CKTag] { try enter("tags"); return [CKTag(id: "com", name: "Comercial"), CKTag(id: "ext", name: "Hora extra")] }
    func tasks(workspace: String, project: String, priority: RequestPriority) async throws -> [CKTask] { try enter("tasks"); return [] }
    func createTask(workspace: String, project: String, name: String, priority: RequestPriority) async throws -> CKTask {
        try enter("createTask"); return CKTask(id: "t1", name: name, projectId: project)
    }
    func entries(workspace: String, user: String, from: Date, to: Date, priority: RequestPriority) async throws -> [CKTimeEntry] {
        try enter("entries")
        return entriesList.filter { ($0.timeInterval.end ?? .distantFuture) > from && $0.timeInterval.start < to }
    }
    func running(workspace: String, user: String, priority: RequestPriority) async throws -> CKTimeEntry? {
        try enter("running"); return entriesList.first { $0.timeInterval.end == nil }
    }
    /// Pausa no create (para intercalar dois fluxos no MainActor).
    var createDelay: Duration = .zero
    func create(workspace: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        try enter("create")
        if createDelay > .zero { try? await Task.sleep(for: createDelay) }
        let entry = lock.withLock { () -> CKTimeEntry in
            counter += 1
            let e = CKTimeEntry(id: "e\(counter)", description: draft.description, projectId: draft.projectId, taskId: draft.taskId,
                                tagIds: draft.tagIds, billable: draft.billable, timeInterval: CKInterval(start: draft.start, end: draft.end))
            store[e.id] = e
            return e
        }
        return entry
    }
    func update(workspace: String, id: String, _ draft: CKEntryDraft, priority: RequestPriority) async throws -> CKTimeEntry {
        try enter("update")
        let e = CKTimeEntry(id: id, description: draft.description, projectId: draft.projectId, taskId: draft.taskId,
                            tagIds: draft.tagIds, billable: draft.billable, timeInterval: CKInterval(start: draft.start, end: draft.end))
        put(e)
        return e
    }
    func delete(workspace: String, id: String, priority: RequestPriority) async throws { try enter("delete"); remove(id) }
}

final class Clock: @unchecked Sendable { var now: Date; init(_ d: Date) { now = d } }

private let comercial = TagWindow(startMinute: 8 * 60, endMinute: 18 * 60, tagId: "com")
private let extra = TagWindow(startMinute: 18 * 60, endMinute: 22 * 60, tagId: "ext")

@MainActor
private func makeStore(db: HoursDB, api: FakeClockifyAPI, clock: Clock, stateURL: URL? = nil,
                       windows: [TagWindow] = [comercial, extra]) -> ClockifyStore {
    let store = ClockifyStore(db: db, api: api, stateURL: stateURL ?? tempDir().appendingPathComponent("clockify.json"),
                              calendar: cal, now: { clock.now }, hasKey: { true })
    if store.state.config.workspaceId == nil {
        store.updateConfig {
            $0.workspaceId = "w"
            $0.userId = "u"
            $0.projectForRepo = ["proteo": "p1"]
            $0.windows = ["p1": windows]
            $0.enabledSince = t(0, 0)
        }
    }
    return store
}

private func makeDB() throws -> HoursDB {
    let db = try HoursDB(url: tempDir().appendingPathComponent("db.sqlite"))
    db.setProject("proteo", forCwd: "/p/proteo")
    return db
}

private func add(_ db: HoursDB, _ name: String, _ time: Date, session: String = "s1") {
    db.insertEvents([HookEvent(ts: time, event: name, sessionId: session, cwd: "/p/proteo", transcriptPath: nil,
                               toolName: nil, notificationType: nil, branch: "5806-ajuste")], account: "a")
}

@MainActor @Test func promptStartsAutoEntry() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(9, 8))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(9, 7))
    await store.tick()
    #expect(api.count("running") == 1 && api.count("create") == 1)
    #expect(store.state.autoEntries.count == 1 && store.state.autoEntries.first?.running == true)
    #expect(api.entriesList.first?.timeInterval.start == t(9, 0))
    #expect(api.entriesList.first?.description == "5806-ajuste")
    #expect(store.running?.id == store.state.autoEntries.first?.id)
    await store.tick()
    #expect(api.count("create") == 1)
}

@MainActor @Test func runningMemoAvoidsRepeatedChecks() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(9, 1))
    api.put(CKTimeEntry(id: "manual", description: "reunião", projectId: nil, taskId: nil, tagIds: [], billable: false,
                        timeInterval: CKInterval(start: t(8, 0), end: nil)))
    let store = makeStore(db: db, api: api, clock: clock)
    for minute in [0, 2, 4] {
        add(db, "UserPromptSubmit", t(9, minute))
        clock.now = t(9, minute + 1)
        await store.tick()
    }
    #expect(api.count("running") == 1)
    #expect(api.count("create") == 0)
}

@MainActor @Test func idleCloseSplitsByWindows() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(17, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(17, 0))
    await store.tick()
    add(db, "PreToolUse", t(18, 30))
    add(db, "PreToolUse", t(19, 20))
    clock.now = t(21, 30)
    await store.tick()
    let entries = api.entriesList
    #expect(entries.map(\.timeInterval.start) == [t(17, 0), t(18, 0)])
    #expect(entries.map(\.timeInterval.end) == [t(18, 0), t(19, 30)])
    #expect(entries.map(\.tagIds) == [["com"], ["ext"]])
    #expect(store.state.autoEntries.first?.running == false)
    #expect(store.state.cursors[TaskKey(repo: "proteo", branch: "5806-ajuste")] == t(19, 30))
}

@MainActor @Test func closingResumesAfterBudgetFrees() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(17, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(17, 0))
    await store.tick()
    add(db, "PreToolUse", t(18, 30))
    add(db, "PreToolUse", t(19, 20))
    clock.now = t(21, 30)
    api.failNext["create"] = .budgetExhausted(freeAt: t(21, 40))
    await store.tick()
    #expect(store.state.pending.count == 1)
    #expect(api.count("update") == 1)
    clock.now = t(21, 41)
    await store.tick()
    #expect(store.state.pending.isEmpty)
    #expect(api.count("update") == 1)
    #expect(api.entriesList.count == 2)
}

@MainActor @Test func recoveryIsIdempotentAcrossRestarts() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(15, 0))
    let url = tempDir().appendingPathComponent("clockify.json")
    add(db, "UserPromptSubmit", t(8, 5))
    add(db, "PreToolUse", t(9, 50))
    let first = makeStore(db: db, api: api, clock: clock, stateURL: url)
    await first.tick()
    #expect(api.count("create") == 1)
    #expect(api.entriesList.first.map { [$0.timeInterval.start, $0.timeInterval.end] } == [t(8, 0), t(10, 0)])
    let second = makeStore(db: db, api: api, clock: clock, stateURL: url)
    await second.tick()
    #expect(api.count("create") == 1)
}

@MainActor @Test func userSaveAppliesGridAndSplit() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(20, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    await store.save(entryId: nil, CKEntryDraft(start: t(17, 7), end: t(19, 20), description: "revisão", projectId: "p1",
                                                taskId: nil, tagIds: ["manual"], billable: false))
    let entries = api.entriesList
    #expect(entries.map(\.timeInterval.start) == [t(17, 0), t(18, 0)])
    #expect(entries.map(\.timeInterval.end) == [t(18, 0), t(19, 30)])
    #expect(entries.map(\.tagIds) == [["manual", "com"], ["manual", "ext"]])
}

@MainActor @Test func stoppedOnSiteIsRoundedAndReleased() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(10, 0))
    await store.tick()
    var entry = try #require(api.entriesList.first)
    entry.timeInterval.end = t(10, 52)
    api.put(entry)
    clock.now = t(11, 0)
    await store.refreshEntries(force: true)
    #expect(api.entriesList.first?.timeInterval.end == t(11, 0))
    #expect(store.state.autoEntries.first?.running == false)
}

@MainActor @Test func deletedOnSiteReleasesTask() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(10, 0))
    await store.tick()
    api.remove(try #require(api.entriesList.first).id)
    clock.now = t(10, 30)
    await store.refreshEntries(force: true)
    #expect(store.state.autoEntries.isEmpty)
    #expect(store.state.cursors[TaskKey(repo: "proteo", branch: "5806-ajuste")] == t(10, 30))
}

@MainActor @Test func rateLimitedSetsMessage() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(10, 0))
    api.failNext["running"] = .rateLimited(until: t(11, 5))
    await store.tick()
    #expect(store.message == "Limite do Clockify atingido, volta às 11:05")
}


// MARK: Revisão final

private func entry(_ id: String, _ text: String, _ s: Date, _ e: Date?) -> CKTimeEntry {
    CKTimeEntry(id: id, description: text, projectId: "p1", taskId: nil, tagIds: ["com"], billable: false,
                timeInterval: CKInterval(start: s, end: e))
}

@MainActor @Test func staleCacheReloadsBeforeRecovery() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(7, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    await store.refreshEntries(force: true)
    // Enquanto o app estava fechado, o usuário lançou à mão no site.
    api.put(entry("site", "lançado no site", t(8, 0), t(10, 0)))
    add(db, "UserPromptSubmit", t(8, 5))
    add(db, "PreToolUse", t(9, 50))
    clock.now = t(15, 0)
    await store.tick()
    #expect(api.count("entries") == 2)
    #expect(api.count("create") == 0)
}

@MainActor @Test func autoStartOffCreatesNothing() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(15, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    store.updateConfig { $0.autoStart = false }
    add(db, "UserPromptSubmit", t(8, 5))
    add(db, "PreToolUse", t(9, 50))
    add(db, "UserPromptSubmit", t(14, 59))
    await store.tick()
    #expect(api.count("create") == 0)
    #expect(api.count("running") == 0)
}

@MainActor @Test func reenablingResetsEnabledSince() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(15, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    store.updateConfig { $0.autoStart = false }
    clock.now = t(16, 0)
    store.updateConfig { $0.autoStart = true }
    #expect(store.state.config.enabledSince == t(16, 0))
}

@MainActor @Test func networkFailureBacksOff() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(10, 0))
    api.failNext["running"] = .network("offline")
    await store.tick()
    clock.now = t(10, 1).addingTimeInterval(10)
    await store.tick()
    #expect(api.count("running") == 1)
    clock.now = t(10, 3)
    await store.tick()
    #expect(api.count("running") == 2)
    #expect(api.count("create") == 1)
}

@MainActor @Test func rejectedPendingWriteIsDropped() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(17, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(17, 0))
    await store.tick()
    add(db, "PreToolUse", t(18, 30))
    add(db, "PreToolUse", t(19, 20))
    clock.now = t(21, 30)
    api.failNext["update"] = .http(404)
    await store.tick()
    #expect(store.state.pending.isEmpty)
    #expect(store.message != nil)
}

@MainActor @Test func connectingEnablesAutoStart() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(9, 0))
    let store = ClockifyStore(db: db, api: api, stateURL: tempDir().appendingPathComponent("c.json"), calendar: cal,
                              now: { clock.now }, hasKey: { true })
    _ = await store.testConnection()
    #expect(store.state.config.enabledSince == t(9, 0))
}

@MainActor @Test func stopUsesFreshEntry() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(10, 0))
    await store.tick()
    var site = try #require(api.entriesList.first)
    site.description = "editado no site"
    api.put(site)
    clock.now = t(10, 40)
    await store.stopRunning()
    #expect(api.entriesList.first?.description == "editado no site")
    #expect(api.entriesList.first?.timeInterval.end == t(10, 45))
}

@MainActor @Test func concurrentFlushDoesNotDuplicate() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(17, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(17, 0))
    await store.tick()
    add(db, "PreToolUse", t(18, 30))
    add(db, "PreToolUse", t(19, 20))
    clock.now = t(21, 30)
    api.failNext["create"] = .budgetExhausted(freeAt: nil)
    await store.tick()
    #expect(store.state.pending.count == 1)
    clock.now = t(21, 45)
    api.createDelay = .milliseconds(50)
    async let a: Void = store.tick()
    async let b: Void = store.save(entryId: nil, CKEntryDraft(start: t(12, 0), end: t(13, 0), description: "almoço de trabalho",
                                                             projectId: "p1", taskId: nil, tagIds: [], billable: false))
    _ = await (a, b)
    let texts = api.entriesList.map { $0.description ?? "" }
    #expect(texts.filter { $0 == "5806-ajuste" }.count == 2)
    #expect(texts.filter { $0 == "almoço de trabalho" }.count == 1)
    #expect(store.state.pending.isEmpty)
}

@MainActor @Test func manualEntryRespectsNeighbours() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(12, 0))
    let store = makeStore(db: db, api: api, clock: clock, windows: [])
    api.put(entry("next", "seguinte", t(9, 50), t(11, 0)))
    await store.refreshEntries(force: true)
    await store.save(entryId: nil, CKEntryDraft(start: t(9, 0), end: t(9, 50), description: "manual", projectId: "p1",
                                                taskId: nil, tagIds: [], billable: false))
    let manual = api.entriesList.first { $0.description == "manual" }
    #expect(manual?.timeInterval.end == t(9, 45))
}

@MainActor @Test func activityFloorAdvancesAfterCleanTick() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(15, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(8, 5))
    add(db, "PreToolUse", t(9, 50))
    await store.tick()
    #expect(store.state.activityFloor == t(13, 0))
}
