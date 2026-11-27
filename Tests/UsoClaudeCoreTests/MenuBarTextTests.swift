import Testing
@testable import UsoClaudeCore

private let u = Usage(session: LimitWindow(utilization: 38.4, resetsAt: nil), weekly: LimitWindow(utilization: 41, resetsAt: nil))

@Test func menuBarTextShowsFreeSession() {
    #expect(menuBarText(u, display: .session) == "62%")
}

@Test func menuBarTextShowsSessionAndWeek() {
    #expect(menuBarText(u, display: .sessionAndWeek) == "62 · 59")
}

@Test func menuBarTextIconOnlyAndMissing() {
    #expect(menuBarText(u, display: .icon) == nil)
    #expect(menuBarText(nil, display: .session) == "–")
}
