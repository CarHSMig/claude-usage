import Foundation
import Testing
@testable import UsoClaudeCore

private let a = Account(label: "a", directory: "/tmp/a")
private let b = Account(label: "b", directory: "/tmp/b")
private let sample = Usage(session: LimitWindow(utilization: 10, resetsAt: nil),
                           weekly: LimitWindow(utilization: 20, resetsAt: nil))

private actor FakeSource: UsageSource {
    var credentials: [String: Credential] = [:]
    var results: [String: [Result<Usage, Error>]] = [:]
    var fetchCount = 0
    var identities: [String: AccountIdentity] = [:]
    var identityCalls = 0

    init(credentials: [String: Credential], results: [String: [Result<Usage, Error>]],
         identities: [String: AccountIdentity] = [:]) {
        self.credentials = credentials
        self.results = results
        self.identities = identities
    }

    func identity(token: String) async -> AccountIdentity? {
        identityCalls += 1
        return identities[token]
    }

    func credential(for account: Account) async -> Credential? { credentials[account.label] }

    func fetch(token: String) async throws -> Usage {
        fetchCount += 1
        // O token do fake é o próprio rótulo da conta.
        let next = results[token]!.removeFirst()
        return try next.get()
    }
}

private func valid(_ label: String) -> Credential {
    Credential(accessToken: label, expiresAt: Date().addingTimeInterval(3600))
}

@MainActor @Test func expiredCredentialSkipsFetch() async {
    let source = FakeSource(credentials: ["a": Credential(accessToken: "a", expiresAt: Date().addingTimeInterval(-60))],
                            results: [:])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh()
    #expect(store.states["a"] == .loginExpired)
    #expect(await source.fetchCount == 0)
}

@MainActor @Test func missingCredentialIsLoginExpired() async {
    let source = FakeSource(credentials: ["b": valid("b")], results: ["b": [.success(sample)]])
    let store = UsageStore(accounts: [a, b], source: source)
    await store.refresh()
    #expect(store.states["a"] == .loginExpired)
    #expect(store.states["b"] == .ok(sample, stale: false))
}

@MainActor @Test func unauthorizedIsLoginExpired() async {
    let source = FakeSource(credentials: ["a": valid("a")], results: ["a": [.failure(UsageClientError.unauthorized)]])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh()
    #expect(store.states["a"] == .loginExpired)
}

@MainActor @Test func networkErrorKeepsLastValueAsStale() async {
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(sample), .failure(URLError(.notConnectedToInternet))]])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh()
    await store.refresh()
    #expect(store.states["a"] == .ok(sample, stale: true))
}

@MainActor @Test func networkErrorWithoutPreviousValueIsUnavailable() async {
    let source = FakeSource(credentials: ["a": valid("a")], results: ["a": [.failure(URLError(.timedOut))]])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh()
    #expect(store.states["a"] == .unavailable)
}

@Test func liveSourceDoesNotCacheResponses() {
    #expect(LiveUsageSource.session.configuration.urlCache == nil)
}

@MainActor @Test func debounceSkipsWithin10s() async {
    let source = FakeSource(credentials: ["a": valid("a")], results: ["a": [.success(sample), .success(sample)]])
    let store = UsageStore(accounts: [a], source: source)
    let t = Date()
    await store.refreshIfIdle(now: t)
    await store.refreshIfIdle(now: t.addingTimeInterval(5))
    #expect(await source.fetchCount == 1)
}

@MainActor @Test func recommendedLabelUsesOkStates() async {
    let busy = Usage(session: LimitWindow(utilization: 0, resetsAt: nil), weekly: LimitWindow(utilization: 100, resetsAt: nil))
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.success(busy)], "b": [.success(sample)]])
    let store = UsageStore(accounts: [a, b], source: source)
    await store.refresh()
    #expect(store.recommendedLabel == "b")
}

@Test func parseCredentialReadsOauth() {
    let json = #"{"mcpOAuth":{},"claudeAiOauth":{"accessToken":"tok","refreshToken":"r","expiresAt":1800000000000}}"#
    let c = parseCredential(Data(json.utf8))
    #expect(c?.accessToken == "tok")
    #expect(c?.expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
}

@Test func parseCredentialWithoutOauthKeyIsNil() {
    #expect(parseCredential(Data(#"{"mcpOAuth":{}}"#.utf8)) == nil)
}

@MainActor @Test func accountRefreshFetchesOnlyThatAccount() async {
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.success(sample)], "b": [.success(sample)]])
    let store = UsageStore(accounts: [a, b], source: source)
    await store.refreshIfIdle(account: "b")
    #expect(await source.fetchCount == 1)
    #expect(store.states["a"] == .loading)
    #expect(store.states["b"] == .ok(sample, stale: false))
    #expect(store.refreshing.isEmpty)
}

@MainActor @Test func accountRefreshDebouncesPerAccount() async {
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.success(sample), .success(sample)], "b": [.success(sample)]])
    let store = UsageStore(accounts: [a, b], source: source)
    let t = Date()
    await store.refreshIfIdle(account: "a", now: t)
    await store.refreshIfIdle(account: "a", now: t.addingTimeInterval(2))
    #expect(await source.fetchCount == 1)
    await store.refreshIfIdle(account: "b", now: t.addingTimeInterval(2))
    #expect(await source.fetchCount == 2)
    await store.refreshIfIdle(account: "a", now: t.addingTimeInterval(6))
    #expect(await source.fetchCount == 3)
}

private func usage(session: Double, resetsAt: Date? = nil) -> Usage {
    Usage(session: LimitWindow(utilization: session, resetsAt: resetsAt), weekly: LimitWindow(utilization: 20, resetsAt: nil))
}

@MainActor @Test func rateLimitPausesAccountAndKeepsNumbers() async {
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(sample), .failure(UsageClientError.rateLimited(retryAfter: nil)), .success(sample)]])
    let store = UsageStore(accounts: [a], source: source)
    let t = Date()
    await store.refresh(now: t)
    await store.refresh(now: t.addingTimeInterval(150))
    #expect(store.states["a"] == .ok(sample, stale: true))
    #expect(store.rateLimitedUntil["a"] == t.addingTimeInterval(150 + 300))
    // Dentro da pausa nenhuma consulta é feita, nem por clique nem pelo ciclo automático.
    await store.refresh(now: t.addingTimeInterval(300))
    await store.refreshIfIdle(account: "a", now: t.addingTimeInterval(400))
    #expect(await source.fetchCount == 2)
    // Passada a pausa volta a consultar e, com sucesso, limpa o aviso.
    await store.refresh(now: t.addingTimeInterval(460))
    #expect(await source.fetchCount == 3)
    #expect(store.states["a"] == .ok(sample, stale: false))
    #expect(store.rateLimitedUntil["a"] == nil)
}

@MainActor @Test func rateLimitWithoutNumbersIsUnavailableAndOtherAccountKeepsRefreshing() async {
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.failure(UsageClientError.rateLimited(retryAfter: nil))],
                                      "b": [.success(sample), .success(sample)]])
    let store = UsageStore(accounts: [a, b], source: source)
    let t = Date()
    await store.refresh(now: t)
    #expect(store.states["a"] == .unavailable)
    #expect(store.rateLimitedUntil["a"] != nil)
    await store.refresh(now: t.addingTimeInterval(150))
    #expect(await source.fetchCount == 3)
}

@MainActor @Test func backoffDoublesAndHonorsRetryAfter() {
    #expect(UsageStore.backoffDelay(failures: 1, retryAfter: nil) == 300)
    #expect(UsageStore.backoffDelay(failures: 2, retryAfter: nil) == 600)
    #expect(UsageStore.backoffDelay(failures: 3, retryAfter: nil) == 1200)
    #expect(UsageStore.backoffDelay(failures: 9, retryAfter: nil) == 1800)
    #expect(UsageStore.backoffDelay(failures: 1, retryAfter: 900) == 900)
    #expect(UsageStore.backoffDelay(failures: 1, retryAfter: 99_999) == 3600)
}

@MainActor @Test func identityIsFetchedOnlyWhenTokenChanges() async {
    let me = AccountIdentity(uuid: "u1", email: "eu@exemplo.com", plan: "Max")
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(sample), .success(sample)]], identities: ["a": me])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh()
    await store.refresh()
    #expect(store.identities["a"] == me)
    #expect(await source.identityCalls == 1)
}

@MainActor @Test func missingIdentityRetriesOnlyAfterAWhile() async {
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(sample), .success(sample), .success(sample)]])
    let store = UsageStore(accounts: [a], source: source)
    let t = Date()
    await store.refresh(now: t)
    await store.refresh(now: t.addingTimeInterval(150))
    #expect(await source.identityCalls == 1)
    await store.refresh(now: t.addingTimeInterval(700))
    #expect(await source.identityCalls == 2)
    #expect(store.identities["a"] == nil)
}

@MainActor @Test func foldersLoggedIntoTheSameAccountAreFlagged() async {
    let same = AccountIdentity(uuid: "u1", email: "eu@exemplo.com", plan: nil)
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.success(sample)], "b": [.success(sample)]],
                            identities: ["a": same, "b": same])
    let store = UsageStore(accounts: [a, b], source: source)
    await store.refresh()
    #expect(store.sharedLogin(for: "a") == ["b"])
    #expect(store.sharedLogin(for: "b") == ["a"])
    #expect(store.columns == [[a, b]])
    // Os avisos e o ícone do Dock tratam as duas pastas como uma conta só.
    #expect(Array(store.freshUsageByColumn.keys) == ["a + b"])
    #expect(store.columnName(containing: "b") == "a + b")
}

@MainActor @Test func mergedColumnShowsTheFolderWithFreshNumbers() async {
    let same = AccountIdentity(uuid: "u1", email: "eu@exemplo.com", plan: nil)
    let source = FakeSource(credentials: ["a": valid("a"), "b": valid("b")],
                            results: ["a": [.success(sample), .failure(URLError(.notConnectedToInternet))],
                                      "b": [.success(sample), .success(sample)]],
                            identities: ["a": same, "b": same])
    let store = UsageStore(accounts: [a, b], source: source)
    let t = Date()
    await store.refresh(now: t)
    #expect(store.representative(of: [a, b]) == "a")
    await store.refresh(now: t.addingTimeInterval(150))
    // "a" ficou com números antigos; a coluna passa a mostrar "b".
    #expect(store.representative(of: [a, b]) == "b")
}

@MainActor @Test func exhaustionProjectedFromSessionPace() async {
    let t = Date()
    let reset = t.addingTimeInterval(4 * 3600)
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(usage(session: 10, resetsAt: reset)),
                                            .success(usage(session: 40, resetsAt: reset))]])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh(now: t)
    #expect(store.sessionExhaustion(for: "a", now: t) == nil)
    // 30 pontos em 30 min = 1 ponto/min: faltam 60 pontos, ou 60 min.
    await store.refresh(now: t.addingTimeInterval(1800))
    #expect(store.sessionExhaustion(for: "a", now: t.addingTimeInterval(1800)) == t.addingTimeInterval(1800 + 3600))
}

@MainActor @Test func renewedSessionRestartsTheHistory() async {
    let t = Date()
    let reset = t.addingTimeInterval(3600)
    let nextReset = reset.addingTimeInterval(5 * 3600)
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(usage(session: 80, resetsAt: reset)),
                                            .success(usage(session: 2, resetsAt: nextReset)),
                                            .success(usage(session: 4, resetsAt: nextReset))]])
    let store = UsageStore(accounts: [a], source: source)
    await store.refresh(now: t)
    await store.refresh(now: t.addingTimeInterval(3700))
    await store.refresh(now: t.addingTimeInterval(4300))
    // Só valem as duas leituras da janela nova: 2 pontos em 10 min, bem abaixo do que esgota antes de renovar.
    #expect(store.sessionExhaustion(for: "a", now: t.addingTimeInterval(4300)) == nil)
}

@MainActor @Test func sessionSamplesResetWhenWindowRenews() async {
    let source = FakeSource(credentials: ["a": valid("a")],
                            results: ["a": [.success(usage(session: 10)), .success(usage(session: 14)), .success(usage(session: 2))]])
    let store = UsageStore(accounts: [a], source: source)
    let t = Date()
    await store.refresh(now: t)
    await store.refresh(now: t.addingTimeInterval(150))
    #expect(store.sessionSamples(for: "a").map(\.utilization) == [10, 14])
    await store.refresh(now: t.addingTimeInterval(300))
    #expect(store.sessionSamples(for: "a").map(\.utilization) == [2])
    #expect(store.sessionSamples(for: "zzz").isEmpty)
}
