import Foundation
import Testing
@testable import UsoClaudeCore

private let base = Date(timeIntervalSince1970: 1_793_000_000)
private func m(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }

private func budget(_ count: Int, at minute: Double = 0) -> RequestBudget {
    var b = RequestBudget()
    for _ in 0..<count { b.record(now: m(minute)) }
    return b
}

@Test func allowsUpToLimit() {
    #expect(budget(29).allows(.automatic, now: m(1)))
    #expect(!budget(30).allows(.automatic, now: m(1)))
    // Ação pedida pelo usuário sempre tenta (só um 429 real bloqueia).
    #expect(budget(30).allows(.user, now: m(1)))
}

@Test func refundRemovesLastStamp() {
    var b = budget(30)
    b.refundLast()
    #expect(b.used(now: m(1)) == 29)
}

@Test func refreshKeepsReserve() {
    #expect(budget(24).allows(.refresh, now: m(1)))
    #expect(!budget(25).allows(.refresh, now: m(1)))
    #expect(budget(25).allows(.user, now: m(1)))
}

@Test func oldStampsExpire() {
    let b = budget(30)
    #expect(b.allows(.automatic, now: m(61)))
    #expect(b.used(now: m(61)) == 0)
    #expect(b.freeAt(now: m(1)) == m(60))
    #expect(b.freeAt(now: m(61)) == nil)
}

@Test func rateLimitedBlocksUntilOldestExpires() {
    var b = RequestBudget()
    b.record(now: m(5))
    b.record(now: m(20))
    b.rateLimited(now: m(40))
    #expect(b.blockedUntil == m(65))
    #expect(!b.allows(.user, now: m(64)))
    #expect(b.allows(.user, now: m(65)))
    var empty = RequestBudget()
    empty.rateLimited(now: m(0))
    #expect(empty.blockedUntil == m(60))
}

@Test func budgetRoundTripsAsJSON() throws {
    let b = budget(3)
    #expect(try JSONDecoder().decode(RequestBudget.self, from: JSONEncoder().encode(b)) == b)
}
