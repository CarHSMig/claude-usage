import Foundation
import Testing
@testable import UsoClaudeCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func snapshot(age: TimeInterval = 60) -> StatusSnapshot {
    StatusSnapshot(generatedAt: now.addingTimeInterval(-age), recommended: "claude", accounts: [
        .init(label: "claude", session: 38, weekly: 41, sessionResetsAt: nil, exhaustsAt: nil),
        .init(label: "proteo", session: 92, weekly: 77, sessionResetsAt: nil, exhaustsAt: now.addingTimeInterval(1800)),
        .init(label: "pessoal", session: nil, weekly: nil, sessionResetsAt: nil, exhaustsAt: nil),
    ])
}

@Test func statusTextMissingSnapshot() {
    let result = statusText(nil, now: now)
    #expect(result.text == "sem dados recentes (abra o Uso Claude)")
    #expect(result.exitCode == 1)
}

@Test func statusTextStaleSnapshot() {
    #expect(statusText(snapshot(age: 16 * 60), now: now).exitCode == 1)
}

@Test func statusTextListsAccountsAndRecommendation() {
    let result = statusText(snapshot(), now: now)
    #expect(result.exitCode == 0)
    let lines = result.text.split(separator: "\n").map(String.init)
    #expect(lines.first == "Use claude (62% livre)")
    #expect(lines.contains("claude: sessão 38% · semana 41%"))
    #expect(lines.contains { $0.hasPrefix("proteo: sessão 92% · semana 77% · acaba ~") })
    #expect(lines.contains("pessoal: sem leitura"))
}

@Test func snapshotRoundTripsJSON() throws {
    let original = snapshot()
    let decoded = try StatusSnapshot.decode(original.encoded())
    #expect(decoded == original)
}
