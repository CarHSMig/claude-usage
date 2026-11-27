import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
}()
private let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 27))!
private func at(_ h: Double) -> Date { day.addingTimeInterval(h * 3600) }

private func report() -> HoursReport {
    let intervals = [
        StoredInterval(account: "claude", sessionId: "s1", project: "usage-tokens", start: at(10), end: at(11.5), source: "hook"),
        StoredInterval(account: "proteo", sessionId: "s2", project: "proteo", start: at(9), end: at(9.75), source: "hook"),
    ]
    return makeReport(intervals, period: .day(day), now: at(23), calendar: cal)
}

@Test func csvHasHeaderAndOneRowPerSession() {
    let csv = csvReport(report(), titles: ["s1": "Redesenho", "s2": "Auditoria"], calendar: cal)
    let lines = csv.split(separator: "\n").map(String.init)
    #expect(lines.first == "projeto,conta,sessao,titulo,inicio,horas")
    #expect(lines.count == 3)
    #expect(lines.contains("usage-tokens,claude,s1,Redesenho,2026-11-27 10:00,1.50"))
    #expect(lines.contains("proteo,proteo,s2,Auditoria,2026-11-27 09:00,0.75"))
}

@Test func csvQuotesCommasQuotesAndNewlines() {
    let csv = csvReport(report(), titles: ["s1": "Ajuste, \"fino\"\nlinha"], calendar: cal)
    #expect(csv.contains("s1,\"Ajuste, \"\"fino\"\"\nlinha\",2026-11-27 10:00"))
}

@Test func summaryListsProjectsDoneAndPending() {
    let notes = [NoteLine(text: "Hoje:"), NoteLine(text: "subir build", done: true), NoteLine(text: "revisar PR"),
                 NoteLine(text: "- obs solta")]
    let text = dailySummary(day: day, report: report(), notes: notes, calendar: cal)
    let lines = text.split(separator: "\n").map(String.init)
    #expect(lines.first == "## Resumo de sex, 27/11")
    #expect(lines.contains("**Horas de IA:** 2h 15min"))
    #expect(lines.contains("- usage-tokens: 1h30"))
    #expect(lines.contains("- proteo: 45min"))
    #expect(lines.contains("**Concluído:**"))
    #expect(lines.contains("- subir build"))
    #expect(lines.contains("**Pendente:**"))
    #expect(lines.contains("- revisar PR"))
    #expect(!text.contains("obs solta"))
}

@Test func summaryOmitsEmptySections() {
    let empty = makeReport([], period: .day(day), now: at(23), calendar: cal)
    let text = dailySummary(day: day, report: empty, notes: [NoteLine(text: "revisar PR")], calendar: cal)
    #expect(!text.contains("Horas de IA"))
    #expect(!text.contains("Concluído"))
    #expect(text.contains("**Pendente:**"))
}
