import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
}()

private func at(_ month: Int, _ day: Int, _ h: Int, _ m: Int) -> Date {
    cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m))!
}
private func mon(_ h: Int, _ m: Int) -> Date { at(11, 30, h, m) } // segunda
private func fri(_ h: Int, _ m: Int) -> Date { at(12, 4, h, m) }
private func sat(_ h: Int, _ m: Int) -> Date { at(12, 5, h, m) }

private let comercial = TagWindow(id: UUID(), startMinute: 8 * 60, endMinute: 18 * 60, weekdays: [2, 3, 4, 5, 6], tagId: "com")
private let extra = TagWindow(id: UUID(), startMinute: 18 * 60, endMinute: 22 * 60, weekdays: [2, 3, 4, 5, 6], tagId: "ext")

@Test func splitsAtBoundary() {
    #expect(splitByWindows(start: mon(17, 0), end: mon(19, 30), windows: [comercial, extra], calendar: cal)
            == [EntrySegment(start: mon(17, 0), end: mon(18, 0), tagId: "com"),
                EntrySegment(start: mon(18, 0), end: mon(19, 30), tagId: "ext")])
}

@Test func insideOneWindowIsOneSegment() {
    #expect(splitByWindows(start: mon(9, 0), end: mon(11, 0), windows: [comercial], calendar: cal)
            == [EntrySegment(start: mon(9, 0), end: mon(11, 0), tagId: "com")])
}

@Test func outsideWindowsHasNilTag() {
    #expect(splitByWindows(start: mon(6, 0), end: mon(7, 0), windows: [comercial], calendar: cal)
            == [EntrySegment(start: mon(6, 0), end: mon(7, 0), tagId: nil)])
}

@Test func splitsAcrossMidnightAndWeekday() {
    let noite = TagWindow(id: UUID(), startMinute: 22 * 60, endMinute: 6 * 60, weekdays: [2, 3, 4, 5, 6], tagId: "noi")
    #expect(splitByWindows(start: fri(21, 0), end: sat(1, 0), windows: [extra, noite], calendar: cal)
            == [EntrySegment(start: fri(21, 0), end: fri(22, 0), tagId: "ext"),
                EntrySegment(start: fri(22, 0), end: sat(1, 0), tagId: "noi")])
    #expect(windowTag(at: sat(23, 0), windows: [noite], calendar: cal) == nil)
    #expect(windowTag(at: sat(5, 0), windows: [noite], calendar: cal) == "noi")
}

@Test func detectsOverlap() {
    #expect(!windowsOverlap([comercial, extra]))
    #expect(windowsOverlap([comercial, TagWindow(id: UUID(), startMinute: 17 * 60, endMinute: 19 * 60, weekdays: [2], tagId: "x")]))
    #expect(!windowsOverlap([comercial, TagWindow(id: UUID(), startMinute: 9 * 60, endMinute: 10 * 60, weekdays: [7], tagId: "x")]))
    // Faixa de sexta que cruza a meia-noite sobrepõe a de sábado de manhã.
    let noite = TagWindow(id: UUID(), startMinute: 22 * 60, endMinute: 6 * 60, weekdays: [6], tagId: "n")
    #expect(windowsOverlap([noite, TagWindow(id: UUID(), startMinute: 5 * 60, endMinute: 7 * 60, weekdays: [7], tagId: "s")]))
}

@Test func keepsManualTags() {
    #expect(segmentTags(["manual", "com"], segmentTag: "ext", windows: [comercial, extra]) == ["manual", "ext"])
    #expect(segmentTags(["com"], segmentTag: nil, windows: [comercial]) == [])
    #expect(segmentTags(["ext"], segmentTag: "ext", windows: [extra]) == ["ext"])
}
