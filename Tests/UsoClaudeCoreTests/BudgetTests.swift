import Foundation
import Testing
@testable import UsoClaudeCore

@Test func budgetUnderPace() {
    let status = budgetStatus(used: 4 * 3600, weeklyBudget: 20 * 3600, elapsedFraction: 0.5)
    #expect(status == BudgetStatus(fraction: 0.2, projectedOver: false))
}

@Test func budgetProjectedOver() {
    let status = budgetStatus(used: 8 * 3600, weeklyBudget: 20 * 3600, elapsedFraction: 0.25)
    #expect(status.projectedOver)
    #expect(status.fraction == 0.4)
}

@Test func budgetIgnoresTinyElapsed() {
    // Na primeira hora da semana, 30 min não projetam estouro de uma meta de 20 h.
    let status = budgetStatus(used: 30 * 60, weeklyBudget: 20 * 3600, elapsedFraction: 0.001)
    #expect(!status.projectedOver)
}

@Test func weekElapsedFractionMidWeek() {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 2
    cal.timeZone = .gmt
    let monday = cal.date(from: DateComponents(year: 2026, month: 11, day: 23))!
    #expect(weekElapsedFraction(now: monday.addingTimeInterval(3.5 * 86400), calendar: cal) == 0.5)
}
