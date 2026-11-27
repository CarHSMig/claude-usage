import Foundation
import Testing
@testable import UsoClaudeCore

// MARK: Gravar accounts.json pelos Ajustes

@Test func encodedAccountsRoundTripAndShortenHome() throws {
    let accounts = [Account(label: "pessoal", directory: "/Users/u/.claude"),
                    Account(label: "trabalho", directory: "/opt/cc")]
    let data = try AccountConfig.encode(accounts, home: "/Users/u")
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"~/.claude\""))
    #expect(text.contains("\"/opt/cc\""))
    #expect(try AccountConfig.parse(data, home: "/Users/u") == accounts)
}

@Test func encodeRejectsWhatParseWouldReject() {
    #expect(throws: AccountConfigError.self) {
        try AccountConfig.encode([Account(label: "com espaço", directory: "/Users/u/.claude")], home: "/Users/u")
    }
    #expect(throws: AccountConfigError.self) {
        try AccountConfig.encode([Account(label: "a", directory: "/Users/u/.claude"),
                                  Account(label: "a", directory: "/Users/u/.claude-2")], home: "/Users/u")
    }
    #expect(throws: AccountConfigError.self) { try AccountConfig.encode([], home: "/Users/u") }
}

@Test func saveWritesFileThatLoads() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = dir.appendingPathComponent("accounts.json")
    let accounts = [Account(label: "claude", directory: "/Users/u/.claude")]
    try AccountConfig.save(accounts, to: url, home: "/Users/u")
    let loaded = AccountConfig.load(from: url, home: "/Users/u")
    #expect(loaded.warning == nil)
    #expect(loaded.accounts == accounts)
}

// MARK: Aviso de renovação opcional

private let now = ISO8601DateFormatter().date(from: "2026-10-27T03:00:00Z")!
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    return c
}()

private func usage(_ session: Double, sessionResets: Double = 160) -> Usage {
    Usage(session: LimitWindow(utilization: session, resetsAt: now.addingTimeInterval(sessionResets * 60)),
          weekly: LimitWindow(utilization: 10, resetsAt: now.addingTimeInterval(3 * 86400)))
}

@Test func renewalAlertCanBeTurnedOffButStillRearms() {
    var notified: [String: Double] = [:]
    _ = evaluateAlerts(["proteo": usage(96)], notified: &notified, notifyRenewals: false, now: now, calendar: cal)
    let reset = evaluateAlerts(["proteo": usage(3, sessionResets: 300)], notified: &notified,
                               notifyRenewals: false, now: now, calendar: cal)
    #expect(reset.isEmpty)
    let again = evaluateAlerts(["proteo": usage(85, sessionResets: 300)], notified: &notified,
                               notifyRenewals: false, now: now, calendar: cal)
    #expect(again.map(\.title) == ["proteo: sessão em 85%"])
}

@Test func customThresholdIsHonored() {
    var notified: [String: Double] = [:]
    #expect(evaluateAlerts(["proteo": usage(70)], notified: &notified, threshold: 90, now: now, calendar: cal).isEmpty)
    #expect(evaluateAlerts(["proteo": usage(70)], notified: &notified, threshold: 60, now: now, calendar: cal)
        .map(\.title) == ["proteo: sessão em 70%"])
}
