import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
}()
private func t(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: h, minute: m))! }

private let task = TaskKey(repo: "proteo", branch: "5806-ajuste")
private let other = TaskKey(repo: "proteo", branch: "outra")
private func ev(_ name: String, _ time: Date, _ key: TaskKey, _ session: String = "s1") -> (task: TaskKey, event: ActivityEvent) {
    (key, ActivityEvent(ts: time, event: name, sessionId: session, cwd: "/p/\(key.repo)", branch: key.branch))
}
private func prompt(_ time: Date, _ key: TaskKey = task, _ s: String = "s1") -> (task: TaskKey, event: ActivityEvent) { ev("UserPromptSubmit", time, key, s) }
private func tool(_ time: Date, _ key: TaskKey = task, _ s: String = "s1") -> (task: TaskKey, event: ActivityEvent) { ev("PreToolUse", time, key, s) }

private let comercial = TagWindow(startMinute: 8 * 60, endMinute: 18 * 60, tagId: "com")
private let config = EngineConfig(enabledSince: t(0, 0), idleLimit: 7200, projectForRepo: ["proteo": "p1"], windows: ["p1": [comercial]])

private func input(now: Date, _ activity: [(task: TaskKey, event: ActivityEvent)], auto: [AutoEntry] = [],
                   cursors: [TaskKey: Date] = [:], running: RunningState = .none, known: [CKTimeEntry] = [],
                   cover: Date? = t(0, 0)) -> EngineInput {
    EngineInput(now: now, activity: activity, autoEntries: auto, cursors: cursors, running: running,
                knownEntries: known, entriesCoverFrom: cover)
}
private func entry(_ id: String, _ s: Date, _ e: Date?) -> CKTimeEntry {
    CKTimeEntry(id: id, description: "x", projectId: nil, taskId: nil, tagIds: [], billable: false, timeInterval: CKInterval(start: s, end: e))
}
private func running(_ start: Date, last: Date) -> AutoEntry {
    AutoEntry(id: "a1", task: task, start: start, lastActivity: last, sessionIds: ["s1"], running: true)
}
private func starts(_ actions: [EngineAction]) -> [EntryPlan] { actions.compactMap { if case .start(let p) = $0 { p } else { nil } } }
private func closed(_ actions: [EngineAction]) -> [EntryPlan] { actions.compactMap { if case .createClosed(let p) = $0 { p } else { nil } } }

@Test func startsWhenNothingRunning() {
    let actions = planClockify(input(now: t(9, 8), [prompt(t(9, 7))]), config: config, calendar: cal)
    #expect(actions == [.start(EntryPlan(task: task, start: t(9, 0), end: nil, description: "5806-ajuste", projectId: "p1",
                                         tagIds: ["com"], sessionIds: ["s1"], lastActivity: t(9, 7)))])
}

@Test func asksBeforeStartingWhenUnknown() {
    #expect(planClockify(input(now: t(9, 8), [prompt(t(9, 7))], running: .unknown), config: config, calendar: cal) == [.checkRunning])
}

@Test func doesNothingWhenOtherRunning() {
    #expect(planClockify(input(now: t(9, 8), [prompt(t(9, 7))], running: .other), config: config, calendar: cal).isEmpty)
}

@Test func closesAfterIdle() {
    let actions = planClockify(input(now: t(12, 53), [prompt(t(9, 0)), tool(t(10, 52))], auto: [running(t(9, 0), last: t(10, 52))],
                                     running: .own("a1")), config: config, calendar: cal)
    #expect(actions.contains(.close(id: "a1", end: t(11, 0))))
}

@Test func staysOpenWithinIdle() {
    let actions = planClockify(input(now: t(12, 51), [prompt(t(9, 0)), tool(t(10, 52))], auto: [running(t(9, 0), last: t(10, 0))],
                                     running: .own("a1")), config: config, calendar: cal)
    #expect(!actions.contains { if case .close = $0 { true } else { false } })
    #expect(actions.contains(.touch(id: "a1", lastActivity: t(10, 52), sessionIds: ["s1"])))
}

@Test func otherTaskActivityDoesNotKeepAlive() {
    let actions = planClockify(input(now: t(12, 53), [prompt(t(9, 0)), tool(t(10, 52)), prompt(t(11, 0), other), tool(t(12, 50), other)],
                                     auto: [running(t(9, 0), last: t(10, 52))], running: .own("a1")), config: config, calendar: cal)
    #expect(actions.contains(.close(id: "a1", end: t(11, 0))))
    #expect(starts(actions).isEmpty) // um timer por vez: a outra tarefa espera a entrada fechar
}

@Test func resumeAfterIdleStartsNewEntry() {
    let actions = planClockify(input(now: t(14, 11), [prompt(t(9, 0)), tool(t(10, 52)), prompt(t(14, 10))],
                                     cursors: [task: t(11, 0)], known: [entry("a1", t(9, 0), t(11, 0))]), config: config, calendar: cal)
    #expect(starts(actions).map(\.start) == [t(14, 0)])
}

@Test func deletedEntryRecreatedOnNextPrompt() {
    let actions = planClockify(input(now: t(10, 41), [prompt(t(9, 0)), prompt(t(10, 40))], cursors: [task: t(10, 30)]),
                               config: config, calendar: cal)
    #expect(starts(actions).map(\.start) == [t(10, 30)])
}

@Test func ignoresToolEventsWithoutPrompt() {
    #expect(planClockify(input(now: t(9, 30), [tool(t(9, 0)), tool(t(9, 20))]), config: config, calendar: cal).isEmpty)
}

@Test func ignoresEventsBeforeEnabledSince() {
    var c = config
    c.enabledSince = t(9, 10)
    #expect(planClockify(input(now: t(9, 30), [prompt(t(9, 0)), tool(t(9, 20))]), config: c, calendar: cal).isEmpty)
}

@Test func startNotBeforePreviousEnd() {
    let actions = planClockify(input(now: t(9, 13), [prompt(t(9, 12))], known: [entry("site", t(8, 0), t(9, 10))]), config: config, calendar: cal)
    #expect(starts(actions).map(\.start) == [t(9, 15)])
}

@Test func startsOnlyMostRecentOngoingTask() {
    let actions = planClockify(input(now: t(9, 21), [prompt(t(9, 0), task, "s1"), prompt(t(9, 20), other, "s2")]), config: config, calendar: cal)
    #expect(starts(actions).map(\.task) == [other])
}

@Test func recoveryLoadsEntriesFirst() {
    let actions = planClockify(input(now: t(15, 0), [prompt(t(8, 5)), tool(t(9, 50))], cover: nil), config: config, calendar: cal)
    #expect(actions == [.loadEntries(from: t(8, 5))])
}

@Test func recoveryCreatesClosedEntry() {
    let actions = planClockify(input(now: t(15, 0), [prompt(t(8, 5)), tool(t(9, 50))]), config: config, calendar: cal)
    #expect(closed(actions) == [EntryPlan(task: task, start: t(8, 0), end: t(10, 0), description: "5806-ajuste", projectId: "p1",
                                          tagIds: ["com"], sessionIds: ["s1"], lastActivity: t(9, 50))])
}

@Test func recoverySkipsOverlap() {
    let actions = planClockify(input(now: t(15, 0), [prompt(t(8, 5)), tool(t(9, 50))], known: [entry("site", t(9, 0), t(9, 30))]),
                               config: config, calendar: cal)
    #expect(actions == [.advanceCursor(task, to: t(9, 50))])
}

@Test func recoveryDoesNotOverlapItself() {
    let actions = planClockify(input(now: t(15, 0), [prompt(t(8, 5), task, "s1"), tool(t(9, 50), task, "s1"),
                                                     prompt(t(9, 0), other, "s2"), tool(t(9, 40), other, "s2")]),
                               config: config, calendar: cal)
    #expect(closed(actions).map(\.task) == [task])
    #expect(actions.contains(.advanceCursor(other, to: t(9, 40))))
}

@Test func unmappedRepoHasNoProject() {
    var c = config
    c.projectForRepo = [:]
    let plan = starts(planClockify(input(now: t(9, 8), [prompt(t(9, 7))]), config: c, calendar: cal)).first
    #expect(plan?.projectId == nil && plan?.tagIds == [])
}

// MARK: Revisão final

@Test func recoveryReloadsWhenCacheOlderThanBlock() {
    var i = input(now: t(15, 0), [prompt(t(8, 5)), tool(t(9, 50))])
    i.entriesFetchedAt = t(7, 0)
    #expect(planClockify(i, config: config, calendar: cal) == [.loadEntries(from: t(8, 5))])
    i.entriesFetchedAt = t(14, 0)
    #expect(closed(planClockify(i, config: config, calendar: cal)).count == 1)
}

@Test func autoCloseStopsAtGap() {
    let actions = planClockify(input(now: t(14, 5), [prompt(t(9, 0)), tool(t(10, 0)), prompt(t(14, 0))],
                                     auto: [running(t(9, 0), last: t(9, 30))], running: .own("a1")), config: config, calendar: cal)
    #expect(actions.contains(.close(id: "a1", end: t(10, 0))))
    #expect(actions.contains(.touch(id: "a1", lastActivity: t(10, 0), sessionIds: ["s1"])))
}

@Test func noStartAfterAllWork() {
    // Prompts 15:00–16:59 com o timer do usuário rodando até 17:00: nada a iniciar depois.
    let actions = planClockify(input(now: t(17, 1), [prompt(t(15, 0)), tool(t(16, 59))], known: [entry("u", t(14, 0), t(17, 0))]),
                               config: config, calendar: cal)
    #expect(starts(actions).isEmpty)
    #expect(actions.contains(.advanceCursor(task, to: t(16, 59))))
}

@Test func startDoesNotOverlapLaterEntry() {
    let actions = planClockify(input(now: t(10, 41), [prompt(t(9, 50)), prompt(t(10, 40))], known: [entry("m", t(10, 0), t(10, 30))]),
                               config: config, calendar: cal)
    #expect(starts(actions).map(\.start) == [t(10, 30)])
}

@Test func cursorExcludesBoundaryEvent() {
    // O cursor ficou exatamente num prompt já consumido (que caiu em :15): não pode virar entrada de novo.
    let actions = planClockify(input(now: t(9, 20), [prompt(t(9, 15))], cursors: [task: t(9, 15)]), config: config, calendar: cal)
    #expect(actions.isEmpty)
}

@Test func activityFloorSkipsProcessedHistory() {
    let i = input(now: t(15, 0), [prompt(t(8, 0)), tool(t(9, 0)), prompt(t(14, 30))], auto: [], cursors: [task: t(9, 0)])
    #expect(clockifyActivityFloor(i, config: config) == t(13, 0))
    let withAuto = input(now: t(15, 0), [], auto: [running(t(9, 0), last: t(11, 0))])
    #expect(clockifyActivityFloor(withAuto, config: config) == t(11, 0))
}
