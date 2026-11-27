import Foundation
import Testing
@testable import UsoClaudeCore

private let now = ISO8601DateFormatter().date(from: "2026-10-27T15:00:00Z")!

private func usage(_ session: Double, resetsIn minutes: Double = 120) -> Usage {
    Usage(session: LimitWindow(utilization: session, resetsAt: now.addingTimeInterval(minutes * 60)),
          weekly: LimitWindow(utilization: 30, resetsAt: now.addingTimeInterval(3 * 86400)))
}

@Test func forecastAlertFiresOnceWithinLead() {
    var notified: [String: Double] = [:]
    let exhaustions = ["proteo": now.addingTimeInterval(20 * 60)]
    let first = evaluateForecastAlerts(exhaustions, usages: ["proteo": usage(80)], notified: &notified, lead: 1800, now: now)
    #expect(first.count == 1)
    #expect(first.first?.title.hasPrefix("proteo: sessão acaba ~") == true)
    let again = evaluateForecastAlerts(exhaustions, usages: ["proteo": usage(82)], notified: &notified, lead: 1800, now: now)
    #expect(again.isEmpty)
}

@Test func forecastAlertSilentBeyondLead() {
    var notified: [String: Double] = [:]
    let alerts = evaluateForecastAlerts(["proteo": now.addingTimeInterval(45 * 60)], usages: ["proteo": usage(60)],
                                        notified: &notified, lead: 1800, now: now)
    #expect(alerts.isEmpty)
}

@Test func forecastAlertRearmsOnNewWindow() {
    var notified: [String: Double] = [:]
    _ = evaluateForecastAlerts(["proteo": now.addingTimeInterval(600)], usages: ["proteo": usage(90)],
                               notified: &notified, lead: 1800, now: now)
    let next = evaluateForecastAlerts(["proteo": now.addingTimeInterval(600)], usages: ["proteo": usage(90, resetsIn: 400)],
                                      notified: &notified, lead: 1800, now: now)
    #expect(next.count == 1)
}

@Test func forecastAlertSuggestsRoomyAccount() {
    var notified: [String: Double] = [:]
    let alerts = evaluateForecastAlerts(["proteo": now.addingTimeInterval(600)],
                                        usages: ["proteo": usage(90), "claude": usage(38)],
                                        notified: &notified, lead: 1800, now: now)
    #expect(alerts.first?.body == "No ritmo atual. Use a claude (sessão 62% livre).")
}

@Test func forecastAlertWithoutOtherAccount() {
    var notified: [String: Double] = [:]
    let alerts = evaluateForecastAlerts(["proteo": now.addingTimeInterval(600)], usages: ["proteo": usage(90)],
                                        notified: &notified, lead: 1800, now: now)
    #expect(alerts.first?.body == "No ritmo atual. Nenhuma outra conta com folga.")
}

@Test func forecastAlertDisabledWithZeroLead() {
    var notified: [String: Double] = [:]
    #expect(evaluateForecastAlerts(["proteo": now.addingTimeInterval(60)], usages: ["proteo": usage(99)],
                                   notified: &notified, lead: 0, now: now).isEmpty)
}
