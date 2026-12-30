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
        }
    }
    return store
}


private func makeDB() throws -> HoursDB {
    let db = try HoursDB(url: tempDir().appendingPathComponent("db.sqlite"))
    db.setProject("proteo", forCwd: "/p/proteo")
    db.setProject("usage", forCwd: "/p/usage")
    return db
}

private func add(_ db: HoursDB, _ name: String, _ time: Date, session: String = "s1", repo: String = "proteo",
                 branch: String? = "5806-ajuste") {
    db.insertEvents([HookEvent(ts: time, event: name, sessionId: session, cwd: "/p/\(repo)", transcriptPath: nil,
                               toolName: nil, notificationType: nil, branch: branch)], account: "a")
}

private func named(_ name: String, project: String? = "p1", tags: [String] = []) -> CKEntryDraft {
    CKEntryDraft(start: t(0, 0), end: nil, description: name, projectId: project, taskId: nil, tagIds: tags, billable: false)
}

private func entry(_ id: String, _ text: String, _ s: Date, _ e: Date?) -> CKTimeEntry {
    CKTimeEntry(id: id, description: text, projectId: "p1", taskId: nil, tagIds: ["com"], billable: false,
                timeInterval: CKInterval(start: s, end: e))
}

/// Prompt às 16:02, aviso confirmado às 16:10 como "Relatório".
@MainActor
private func running(_ db: HoursDB, _ api: FakeClockifyAPI, _ clock: Clock, stateURL: URL? = nil) async -> ClockifyStore {
    let store = makeStore(db: db, api: api, clock: clock, stateURL: stateURL)
    add(db, "UserPromptSubmit", t(16, 2))
    clock.now = t(16, 3)
    await store.tick()
    clock.now = t(16, 10)
    store.confirmPrompt(repo: "proteo", draft: named("Relatório"))
    return store
}

// MARK: Aviso

@MainActor @Test func promptAbreAvisoENaoFalaComARede() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(16, 2))
    await store.tick()
    #expect(store.state.prompts == [TimerPrompt(repo: "proteo", branch: "5806-ajuste", promptAt: t(16, 2))])
    #expect(api.count("create") == 0 && api.count("running") == 0)
    #expect(store.state.timers.isEmpty)
}

@MainActor @Test func confirmarCriaTimerComInicioDoPrompt() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    #expect(store.state.prompts.isEmpty)
    let timer = try #require(store.state.timers.first)
    #expect(timer.repo == "proteo" && timer.name == "Relatório" && timer.projectId == "p1")
    #expect(timer.start == t(16, 0))
    #expect(timer.tagIds == ["com"])
    #expect(api.calls.isEmpty)
    #expect(store.promptDefaults(repo: "proteo").projectId == "p1")
}

@MainActor @Test func nomeVazioUsaABranchOuORepositorio() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(16, 2))
    add(db, "UserPromptSubmit", t(16, 2), repo: "usage", branch: nil)
    await store.tick()
    store.confirmPrompt(repo: "proteo", draft: named("  "))
    store.confirmPrompt(repo: "usage", draft: named("", project: nil))
    #expect(store.state.timers.map(\.name).sorted() == ["5806-ajuste", "usage"])
}

@MainActor @Test func agoraNaoNaoPerguntaDeNovoNoBloco() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(16, 2))
    await store.tick()
    store.dismissPrompt(repo: "proteo")
    add(db, "UserPromptSubmit", t(16, 8))
    clock.now = t(16, 9)
    await store.tick()
    #expect(store.state.prompts.isEmpty)
    add(db, "UserPromptSubmit", t(17, 0))
    clock.now = t(17, 1)
    await store.tick()
    #expect(store.state.prompts.map(\.promptAt) == [t(17, 0)])
}

@MainActor @Test func calarProjeto() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(16, 2))
    await store.tick()
    store.muteRepo("proteo")
    #expect(store.state.config.mutedRepos == ["proteo"] && store.state.prompts.isEmpty)
    add(db, "UserPromptSubmit", t(17, 0))
    clock.now = t(17, 1)
    await store.tick()
    #expect(store.state.prompts.isEmpty)
    store.unmuteRepo("proteo")
    await store.tick()
    #expect(store.state.prompts.count == 1)
}

// MARK: Parada e gravação

@MainActor @Test func paradaPorInatividadeGravaEntradaFechada() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    add(db, "UserPromptSubmit", t(16, 20), session: "s2")
    add(db, "PostToolUse", t(16, 21), session: "s3")
    clock.now = t(16, 30)
    await store.tick()
    #expect(store.state.timers.count == 1 && api.count("create") == 0)
    #expect(store.liveChatCount(store.state.timers[0]) == 2)
    clock.now = t(16, 52)
    await store.tick()
    #expect(store.state.timers.isEmpty)
    let entries = api.entriesList
    #expect(entries.count == 1)
    #expect(entries.first?.timeInterval == CKInterval(start: t(16, 0), end: t(16, 30)))
    #expect(entries.first?.description == "Relatório · 2 chats")
    #expect(entries.first?.projectId == "p1" && entries.first?.tagIds == ["com"])
    #expect(store.state.lastTimers["proteo"]?.end == t(16, 30))
    #expect(store.state.pending.isEmpty)
}

@MainActor @Test func retomarCriaEntradaNova() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 40)
    await store.tick()
    add(db, "UserPromptSubmit", t(17, 10))
    clock.now = t(17, 11)
    await store.tick()
    #expect(store.state.prompts.map(\.promptAt) == [t(17, 10)])
    store.resumePrompt(repo: "proteo")
    let timer = try #require(store.state.timers.first)
    #expect(timer.name == "Relatório" && timer.start == t(17, 0) && timer.projectId == "p1" && timer.tagIds == ["com"])
    #expect(api.entriesList.map(\.timeInterval.end) == [t(16, 15)])
}

@MainActor @Test func doisProjetosDoisTimers() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(16, 0))
    add(db, "UserPromptSubmit", t(16, 16), repo: "usage")
    clock.now = t(16, 17)
    await store.tick()
    store.confirmPrompt(repo: "proteo", draft: named("A"))
    store.confirmPrompt(repo: "usage", draft: named("B", project: nil))
    #expect(store.state.timers.map(\.start).sorted() == [t(16, 0), t(16, 15)])
    clock.now = t(16, 40)
    for timer in store.state.timers { await store.stopTimer(id: timer.id) }
    let entries = api.entriesList
    #expect(entries.map(\.description) == ["A · 1 chat", "B · 1 chat"])
    #expect(entries.map(\.timeInterval.start) == [t(16, 0), t(16, 15)])
    #expect(entries.map(\.timeInterval.end) == [t(16, 45), t(16, 45)])
}

@MainActor @Test func semRedeAoPararFicaPendenteENaoDuplica() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 20)
    api.failNext["create"] = .network("offline")
    await store.stopTimer(id: store.state.timers[0].id)
    #expect(store.state.timers.isEmpty)
    #expect(store.state.pending.count == 1 && store.waiting.count == 1)
    #expect(api.entriesList.isEmpty)
    clock.now = t(16, 20).addingTimeInterval(10)
    await store.tick()
    #expect(api.count("create") == 1)
    clock.now = t(16, 25)
    await store.tick()
    #expect(api.entriesList.count == 1 && store.state.pending.isEmpty && store.waiting.isEmpty)
    await store.tick()
    #expect(api.entriesList.count == 1)
}

@MainActor @Test func limiteDoClockifyAvisaEEnviaDepois() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 20)
    api.failNext["create"] = .rateLimited(until: t(17, 5))
    await store.stopTimer(id: store.state.timers[0].id)
    #expect(store.message == "Limite do Clockify atingido, volta às 17:05")
    #expect(store.state.pending.count == 1)
}

@MainActor @Test func gravacaoRecusadaFicaGuardadaEPodeSerReenviada() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 20)
    api.failNext["create"] = .http(400)
    await store.stopTimer(id: store.state.timers[0].id)
    #expect(store.state.pending.isEmpty && api.entriesList.isEmpty)
    #expect(store.state.rejected.map(\.draft.description) == ["Relatório · 1 chat"])
    #expect(store.message?.contains("recusou") == true)
    // Uma ação qualquer do usuário não apaga o aviso da recusa.
    await store.refreshLists(force: true)
    #expect(store.message?.contains("recusou") == true)
    await store.retryRejected(id: store.state.rejected[0].id)
    #expect(store.state.rejected.isEmpty && api.entriesList.count == 1)
}

@MainActor @Test func descartarGravacaoRecusada() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 20)
    api.failNext["create"] = .http(400)
    await store.stopTimer(id: store.state.timers[0].id)
    store.discardRejected(id: store.state.rejected[0].id)
    #expect(store.state.rejected.isEmpty && api.entriesList.isEmpty)
}

@MainActor @Test func avisoVoltaLogoDepoisDeParadaManual() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 17)
    await store.stopTimer(id: store.state.timers[0].id)   // fim gravado: 16:30
    add(db, "UserPromptSubmit", t(16, 20))
    clock.now = t(16, 21)
    await store.tick()
    #expect(store.state.prompts.map(\.promptAt) == [t(16, 20)])
    store.resumePrompt(repo: "proteo")
    #expect(store.state.timers.first?.start == t(16, 30))
}

@MainActor @Test func timerSobreviveAReabertura() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let url = tempDir().appendingPathComponent("clockify.json")
    let store = await running(db, api, clock, stateURL: url)
    let again = makeStore(db: db, api: api, clock: clock, stateURL: url)
    #expect(again.state.timers == store.state.timers && again.state.timers.count == 1)
}

@MainActor @Test func divideNasFaixasAoParar() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(17, 1))
    let store = makeStore(db: db, api: api, clock: clock)
    add(db, "UserPromptSubmit", t(17, 0))
    await store.tick()
    store.confirmPrompt(repo: "proteo", draft: named("Virada", tags: ["manual"]))
    add(db, "UserPromptSubmit", t(18, 30), session: "s2")
    clock.now = t(18, 50)
    await store.stopTimer(id: store.state.timers[0].id)
    let entries = api.entriesList
    #expect(entries.map(\.timeInterval.start) == [t(17, 0), t(18, 0)])
    #expect(entries.map(\.timeInterval.end) == [t(18, 0), t(19, 0)])
    #expect(entries.map(\.tagIds) == [["manual", "com"], ["manual", "ext"]])
    #expect(entries.map(\.description) == ["Virada · 1 chat", "Virada · 1 chat"])
}

// MARK: Página

@MainActor @Test func iniciarPelaPaginaComVinculoUnico() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 7))
    let store = makeStore(db: db, api: api, clock: clock)
    await store.startTimer(named("Pela página"))
    #expect(store.state.timers.map(\.repo) == ["proteo"])
    #expect(store.state.timers.first?.start == t(10, 0))
    await store.startTimer(named("Outra"))
    #expect(store.state.timers.count == 1)
    #expect(store.message == "Já existe um timer em andamento em proteo")
}

@MainActor @Test func avulsoParaEm4hComAviso() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(12, 0))
    let store = makeStore(db: db, api: api, clock: clock)
    await store.startTimer(named("Reunião", project: nil))
    #expect(store.state.timers.first?.repo == nil)
    await store.startTimer(named("Outra", project: nil))
    #expect(store.state.timers.count == 1 && store.message == "Já existe um timer avulso em andamento")
    clock.now = t(16, 0)
    await store.tick()
    #expect(store.state.timers.isEmpty)
    #expect(api.entriesList.map(\.timeInterval) == [CKInterval(start: t(12, 0), end: t(16, 0))])
    #expect(api.entriesList.first?.description == "Reunião")
    #expect(store.state.cutNotice?.contains("4 h") == true)
}

@MainActor @Test func continuarEntradaTiraOSufixoDeChats() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(10, 7))
    let store = makeStore(db: db, api: api, clock: clock)
    await store.continueEntry(entry("e9", "Relatório · 3 chats", t(8, 0), t(9, 0)))
    #expect(store.state.timers.first?.name == "Relatório")
}

@MainActor @Test func editarTimerEmAndamento() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    store.updateTimer(id: store.state.timers[0].id) { $0.name = "Outro nome" }
    #expect(store.state.timers[0].name == "Outro nome")
    #expect(api.calls.isEmpty)
}

// MARK: Migração

@MainActor @Test func entradaAutomaticaAntigaEFechada() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 0))
    let url = tempDir().appendingPathComponent("clockify.json")
    let last = t(15, 40).timeIntervalSinceReferenceDate
    let old = """
    {"config":{"workspaceId":"w","userId":"u","autoStart":true,"idleLimit":7200,"projectForRepo":{"proteo":"p1"},"windows":{}},
    "autoEntries":[{"id":"e1","task":{"repo":"proteo","branch":"main"},"start":0,"lastActivity":\(last),"sessionIds":["s1"],"running":true}],
    "cursors":[],"workspaces":[],"projects":[],"tags":[],"tasks":{},"tasksFetchedAt":{},"weekEntries":[],"pending":[]}
    """
    try Data(old.utf8).write(to: url)
    api.put(CKTimeEntry(id: "e1", description: "main", projectId: "p1", taskId: nil, tagIds: [], billable: false,
                        timeInterval: CKInterval(start: t(15, 0), end: nil)))
    let store = ClockifyStore(db: db, api: api, stateURL: url, calendar: cal, now: { clock.now }, hasKey: { true })
    await store.tick()
    #expect(api.entriesList.first?.timeInterval.end == t(15, 45))
    #expect(store.state.autoEntries.isEmpty)
    await store.tick()
    #expect(api.count("running") == 1)
}

// MARK: Lançamento manual e fila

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

@MainActor @Test func concurrentFlushDoesNotDuplicate() async throws {
    let db = try makeDB(), api = FakeClockifyAPI(), clock = Clock(t(16, 3))
    let store = await running(db, api, clock)
    clock.now = t(16, 20)
    api.failNext["create"] = .budgetExhausted(freeAt: nil)
    await store.stopTimer(id: store.state.timers[0].id)
    #expect(store.state.pending.count == 1)
    clock.now = t(16, 45)
    api.createDelay = .milliseconds(50)
    async let a: Void = store.tick()
    async let b: Void = store.save(entryId: nil, CKEntryDraft(start: t(12, 0), end: t(13, 0), description: "almoço de trabalho",
                                                             projectId: "p1", taskId: nil, tagIds: [], billable: false))
    _ = await (a, b)
    let texts = api.entriesList.map { $0.description ?? "" }
    #expect(texts.filter { $0 == "Relatório · 1 chat" }.count == 1)
    #expect(texts.filter { $0 == "almoço de trabalho" }.count == 1)
    #expect(store.state.pending.isEmpty)
}
