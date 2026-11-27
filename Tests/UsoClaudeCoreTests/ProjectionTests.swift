import Foundation
import Testing
@testable import UsoClaudeCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func sample(_ minutesAgo: Double, _ utilization: Double) -> UsageSample {
    UsageSample(date: now.addingTimeInterval(-minutesAgo * 60), utilization: utilization)
}

@Test func projectsWhenPaceExhaustsBeforeReset() {
    // 20 pontos em 20 min = 1 ponto/min; faltam 50 pontos.
    let result = projectedExhaustion(samples: [sample(20, 30), sample(0, 50)], resetsAt: now.addingTimeInterval(3 * 3600), now: now)
    #expect(result == now.addingTimeInterval(50 * 60))
}

@Test func noProjectionWhenLimitLastsUntilReset() {
    let result = projectedExhaustion(samples: [sample(20, 30), sample(0, 50)], resetsAt: now.addingTimeInterval(30 * 60), now: now)
    #expect(result == nil)
}

@Test func noProjectionWithTooLittleData() {
    #expect(projectedExhaustion(samples: [], resetsAt: nil, now: now) == nil)
    #expect(projectedExhaustion(samples: [sample(0, 50)], resetsAt: nil, now: now) == nil)
    #expect(projectedExhaustion(samples: [sample(5, 30), sample(0, 50)], resetsAt: nil, now: now) == nil)
}

@Test func noProjectionWithoutConsumption() {
    #expect(projectedExhaustion(samples: [sample(30, 50), sample(0, 50)], resetsAt: nil, now: now) == nil)
}

@Test func ignoresSamplesOlderThanAnHour() {
    // A leitura de 90 min atrás (que mostraria ritmo alto) fica de fora; de 40 min para cá o uso estacionou.
    let result = projectedExhaustion(samples: [sample(90, 0), sample(40, 50), sample(0, 50)], resetsAt: nil, now: now)
    #expect(result == nil)
}

@Test func noProjectionWhenAlreadyExhausted() {
    #expect(projectedExhaustion(samples: [sample(20, 90), sample(0, 100)], resetsAt: nil, now: now) == nil)
}

@Test func parseIdentityReadsPlanAndEmail() {
    let max = #"{"account":{"uuid":"u1","email":"a@b.com","has_claude_max":true,"has_claude_pro":false,"full_name":"x"},"organization":{}}"#
    #expect(parseIdentity(Data(max.utf8)) == AccountIdentity(uuid: "u1", email: "a@b.com", plan: "Max"))
    let pro = #"{"account":{"uuid":"u2","email":"c@d.com","has_claude_max":false,"has_claude_pro":true}}"#
    #expect(parseIdentity(Data(pro.utf8))?.plan == "Pro")
    let free = #"{"account":{"uuid":"u3","email":"e@f.com"}}"#
    #expect(parseIdentity(Data(free.utf8))?.plan == nil)
    #expect(parseIdentity(Data(#"{"error":"x"}"#.utf8)) == nil)
}

@Test func summaryJoinsEmailAndPlan() {
    #expect(AccountIdentity(uuid: "u", email: "a@b.com", plan: "Max").summary == "a@b.com · Max")
    #expect(AccountIdentity(uuid: "u", email: "a@b.com", plan: nil).summary == "a@b.com")
}

@Test func sharedLoginsListsOnlyDuplicates() {
    let one = AccountIdentity(uuid: "u1", email: "a@b.com", plan: nil)
    let two = AccountIdentity(uuid: "u2", email: "c@d.com", plan: nil)
    #expect(sharedLogins(["x": one, "y": two]) == [:])
    #expect(sharedLogins(["x": one, "y": one, "z": two]) == ["x": ["y"], "y": ["x"]])
}

@Test func loginGroupsJoinFoldersOfTheSameAccountInOrder() {
    let one = AccountIdentity(uuid: "u1", email: "a@b.com", plan: nil)
    let two = AccountIdentity(uuid: "u2", email: "c@d.com", plan: nil)
    let x = Account(label: "x", directory: "/x"), y = Account(label: "y", directory: "/y")
    let z = Account(label: "z", directory: "/z"), w = Account(label: "w", directory: "/w")
    #expect(loginGroups([x, y, z, w], identities: ["x": one, "y": two, "z": one]) == [[x, z], [y], [w]])
    // Sem identidade conhecida, nada é juntado.
    #expect(loginGroups([x, y], identities: [:]) == [[x], [y]])
}

@Test func clockTextFormatsHourAndMinute() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    // 1_800_000_000 = 2027-01-15 08:00 UTC = 05:00 em São Paulo.
    #expect(clockText(Date(timeIntervalSince1970: 1_800_000_000), calendar: calendar) == "05:00")
}
