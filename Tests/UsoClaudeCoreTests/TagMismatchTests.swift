import Foundation
import Testing
@testable import UsoClaudeCore

private func projects() -> [ProjectRow] {
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    let intervals = [
        StoredInterval(account: "pessoal", sessionId: "s1", project: "proteo", start: day, end: day.addingTimeInterval(2400), source: "hook"),
        StoredInterval(account: "trabalho", sessionId: "s2", project: "proteo", start: day, end: day.addingTimeInterval(600), source: "hook"),
        StoredInterval(account: "trabalho", sessionId: "s3", project: "site", start: day, end: day.addingTimeInterval(4000), source: "hook"),
        StoredInterval(account: "pessoal", sessionId: "s4", project: "dotfiles", start: day, end: day.addingTimeInterval(300), source: "hook"),
    ]
    return makeReport(intervals, period: .day(day), now: day.addingTimeInterval(7200), calendar: Calendar(identifier: .gregorian)).projects
}

private let accountTags: [String: UsageTag] = ["pessoal": .personal, "trabalho": .work]

@Test func mismatchWhenTagsDiffer() {
    let found = tagMismatches(projects(), accountTags: accountTags, projectTags: ["proteo": .work])
    #expect(found == [TagMismatch(project: "proteo", account: "pessoal", seconds: 2400)])
}

@Test func noMismatchWhenTagMissing() {
    #expect(tagMismatches(projects(), accountTags: accountTags, projectTags: [:]).isEmpty)
    #expect(tagMismatches(projects(), accountTags: [:], projectTags: ["proteo": .work]).isEmpty)
}

@Test func mismatchesSortedBySeconds() {
    let found = tagMismatches(projects(), accountTags: accountTags, projectTags: ["proteo": .work, "site": .personal])
    #expect(found.map(\.project) == ["site", "proteo"])
}
