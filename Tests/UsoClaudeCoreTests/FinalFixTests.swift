import Foundation
import Testing
@testable import UsoClaudeCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let fresh = StatusSnapshot(generatedAt: now.addingTimeInterval(-60), recommended: "claude", accounts: [
    .init(label: "claude", session: 38, weekly: 41, sessionResetsAt: nil, exhaustsAt: nil)])
private let stale = StatusSnapshot(generatedAt: now.addingTimeInterval(-3600), recommended: "claude", accounts: fresh.accounts)

// CLI: os três modos recusam dados velhos ou ausentes com a mesma mensagem e saída 1.
@Test func cliJsonRejectsStaleSnapshot() {
    let out = cliOutput(arguments: ["--json"], snapshot: stale, now: now)
    #expect(out.exitCode == 1)
    #expect(out.stderr == "sem dados recentes (abra o Uso Claude)\n")
    #expect(out.stdout.isEmpty)
}

@Test func cliRecommendedRejectsStaleWithSameMessage() {
    let out = cliOutput(arguments: ["recomendada"], snapshot: nil, now: now)
    #expect(out.exitCode == 1)
    #expect(out.stderr == "sem dados recentes (abra o Uso Claude)\n")
}

@Test func cliModesWithFreshSnapshot() {
    #expect(cliOutput(arguments: ["recomendada"], snapshot: fresh, now: now) == CLIOutput(stdout: "claude\n", stderr: "", exitCode: 0))
    let json = cliOutput(arguments: ["--json"], snapshot: fresh, now: now)
    #expect(json.exitCode == 0 && json.stdout.contains("\"recommended\" : \"claude\""))
    #expect(cliOutput(arguments: [], snapshot: fresh, now: now).stdout.hasPrefix("Use claude (62% livre)"))
    #expect(cliOutput(arguments: ["--xyz"], snapshot: fresh, now: now).exitCode == 2)
}

// Meta: semana já encerrada conta como semana inteira (sem projeção); semana atual, a fração decorrida.
@Test func budgetElapsedFractionForPastAndCurrentPeriods() {
    let start = now.addingTimeInterval(-86400 * 3.5), end = start.addingTimeInterval(86400 * 7)
    #expect(periodElapsedFraction(start: start, end: end, now: now) == 0.5)
    #expect(periodElapsedFraction(start: start.addingTimeInterval(-86400 * 14), end: end.addingTimeInterval(-86400 * 14), now: now) == 1)
    #expect(periodElapsedFraction(start: start.addingTimeInterval(86400 * 14), end: end.addingTimeInterval(86400 * 14), now: now) == 0)
}

// Comparação: com o período atual em andamento, o anterior é cortado no mesmo ponto decorrido.
@Test func comparableEndCutsPreviousAtSameElapsedPoint() {
    let current = (start: now.addingTimeInterval(-3600 * 10), end: now.addingTimeInterval(3600 * 14))
    let previous = (start: current.start.addingTimeInterval(-86400), end: current.start)
    #expect(comparablePreviousEnd(current: current, previous: previous, now: now) == previous.start.addingTimeInterval(3600 * 10))
    let past = (start: now.addingTimeInterval(-86400 * 3), end: now.addingTimeInterval(-86400 * 2))
    #expect(comparablePreviousEnd(current: past, previous: (past.start.addingTimeInterval(-86400), past.start), now: now) == past.start)
}
