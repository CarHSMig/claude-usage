import Foundation
import Testing
@testable import UsoClaudeCore

private func usage(session: Double, weekly: Double) -> Usage {
    Usage(session: LimitWindow(utilization: session, resetsAt: nil), weekly: LimitWindow(utilization: weekly, resetsAt: nil))
}

@Test func recommendationSkipsAccountForecastToRunOut() {
    let usages = ["a": usage(session: 50, weekly: 10), "b": usage(session: 20, weekly: 30)]
    #expect(recommended(usages) == "a")
    #expect(recommended(usages, exhausting: ["a"]) == "b")
}

@Test func recommendationFallsBackWhenAllExhausting() {
    let usages = ["a": usage(session: 50, weekly: 10), "b": usage(session: 20, weekly: 30)]
    #expect(recommended(usages, exhausting: ["a", "b"]) == recommended(usages))
}

@Test func recommendationIgnoresUnknownExhaustingLabel() {
    let usages = ["a": usage(session: 50, weekly: 10), "b": usage(session: 20, weekly: 30)]
    #expect(recommended(usages, exhausting: ["zzz"]) == "a")
}
