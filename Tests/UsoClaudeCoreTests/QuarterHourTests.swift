import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
}()

private func t(_ h: Int, _ m: Int, day: Int = 30) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
}

@Test func roundsStartDownEndUp() {
    let r = fitEntry(start: t(9, 7), end: t(10, 52), previousEnd: nil, nextStart: nil, calendar: cal)!
    #expect(r.start == t(9, 0) && r.end == t(11, 0))
}

@Test func onGridStaysPut() {
    #expect(ceilQuarter(t(10, 15), calendar: cal) == t(10, 15))
    #expect(floorQuarter(t(10, 15), calendar: cal) == t(10, 15))
    #expect(ceilQuarter(t(10, 15).addingTimeInterval(1), calendar: cal) == t(10, 30))
}

@Test func minimumFifteenMinutes() {
    let r = fitEntry(start: t(9, 2), end: t(9, 3), previousEnd: nil, nextStart: nil, calendar: cal)!
    #expect(r.start == t(9, 0) && r.end == t(9, 15))
}

@Test func startYieldsToOffGridPreviousEnd() {
    #expect(fitEntry(start: t(9, 12), end: t(10, 0), previousEnd: t(9, 10), nextStart: nil, calendar: cal)!.start == t(9, 15))
}

@Test func endYieldsToNextStart() {
    #expect(fitEntry(start: t(9, 0), end: t(10, 2), previousEnd: nil, nextStart: t(10, 5), calendar: cal)!.end == t(10, 0))
}

@Test func nothingLeftIsNil() {
    #expect(fitEntry(start: t(9, 5), end: t(9, 8), previousEnd: t(9, 10), nextStart: t(9, 14), calendar: cal) == nil)
}
