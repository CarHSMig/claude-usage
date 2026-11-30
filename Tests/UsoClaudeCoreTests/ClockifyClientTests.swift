import Foundation
import Testing
@testable import UsoClaudeCore

/// Respostas fixas por sessão de teste (identificada por um cabeçalho), gravando os pedidos recebidos.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply { var status: Int; var body: String }
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var received: [String: [URLRequest]] = [:]
    private static let lock = NSLock()

    static func session(reply: Reply) -> (URLSession, () -> [URLRequest]) {
        let id = UUID().uuidString
        lock.withLock { replies[id] = reply; received[id] = [] }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        config.httpAdditionalHeaders = ["X-Test-Id": id]
        return (URLSession(configuration: config), { lock.withLock { received[id] ?? [] } })
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "X-Test-Id") ?? ""
        var copy = request
        if copy.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            copy.httpBody = data
        }
        let reply = Self.lock.withLock { () -> Reply? in
            Self.received[id, default: []].append(copy)
            return Self.replies[id]
        } ?? Reply(status: 500, body: "")
        if reply.status < 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func client(_ reply: StubProtocol.Reply, budget: RequestBudget = RequestBudget(), key: String? = "k")
    -> (ClockifyClient, () -> [URLRequest]) {
    let (session, received) = StubProtocol.session(reply: reply)
    let gate = BudgetGate(budget: budget, persist: { _ in })
    return (ClockifyClient(key: { key }, session: session, budget: gate), received)
}

private let entryJSON = #"{"id":"e1","description":"5806","projectId":"p1","taskId":null,"tagIds":["com"],"billable":false,"timeInterval":{"start":"2026-11-30T12:00:00Z","end":null,"duration":null}}"#

@Test func sendsKeyAndPath() async throws {
    let (c, received) = client(.init(status: 200, body: "[\(entryJSON)]"))
    let entry = try await c.running(workspace: "w", user: "u", priority: .automatic)
    #expect(entry?.id == "e1")
    let req = try #require(received().first)
    #expect(req.url?.absoluteString == "https://api.clockify.me/api/v1/workspaces/w/user/u/time-entries?in-progress=true")
    #expect(req.value(forHTTPHeaderField: "X-Api-Key") == "k")
    #expect(req.httpMethod == "GET")
}

@Test func createEncodesUTCDates() async throws {
    let (c, received) = client(.init(status: 201, body: entryJSON))
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    let start = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))!
    let draft = CKEntryDraft(start: start, end: nil, description: "5806", projectId: "p1", taskId: nil, tagIds: ["com"], billable: false)
    _ = try await c.create(workspace: "w", draft, priority: .automatic)
    let req = try #require(received().first)
    #expect(req.httpMethod == "POST")
    #expect(req.url?.path == "/api/v1/workspaces/w/time-entries")
    let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
    #expect(body.contains(#""start":"2026-11-30T12:00:00Z""#))
    #expect(body.contains(#""tagIds":["com"]"#))
    #expect(!body.contains(#""end""#))
}

@Test func decodesEntryWithAndWithoutFraction() throws {
    let decoder = ClockifyCoding.decoder()
    let plain = try decoder.decode(CKTimeEntry.self, from: Data(entryJSON.utf8))
    let fraction = try decoder.decode(CKTimeEntry.self, from: Data(entryJSON.replacingOccurrences(of: "12:00:00Z", with: "12:00:00.123Z").utf8))
    #expect(plain.timeInterval.start == Date(timeIntervalSince1970: 1_796_040_000))
    #expect(abs(fraction.timeInterval.start.timeIntervalSince(plain.timeInterval.start) - 0.123) < 0.001)
    #expect(plain.timeInterval.end == nil)
}

@Test func runningEmptyArrayIsNil() async throws {
    let (c, _) = client(.init(status: 200, body: "[]"))
    #expect(try await c.running(workspace: "w", user: "u", priority: .automatic) == nil)
}

@Test func http429BlocksBudget() async throws {
    let (c, received) = client(.init(status: 429, body: ""))
    await #expect(throws: ClockifyError.self) { _ = try await c.user(priority: .user) }
    do {
        _ = try await c.user(priority: .user)
        Issue.record("deveria lançar")
    } catch let error as ClockifyError {
        if case .budgetExhausted = error {} else { Issue.record("esperava budgetExhausted, veio \(error)") }
    }
    #expect(received().count == 1)
}

@Test func budgetExhaustedSkipsNetwork() async throws {
    var full = RequestBudget()
    for _ in 0..<30 { full.record(now: Date()) }
    let (c, received) = client(.init(status: 200, body: "[]"), budget: full)
    await #expect(throws: ClockifyError.self) { _ = try await c.workspaces(priority: .automatic) }
    #expect(received().isEmpty)
}

@Test func missingKeyThrowsNoKey() async throws {
    let (c, received) = client(.init(status: 200, body: "{}"), key: nil)
    await #expect(throws: ClockifyError.noKey) { _ = try await c.user(priority: .user) }
    #expect(received().isEmpty)
}

@Test func unauthorizedMapsStatus() async throws {
    let (c, _) = client(.init(status: 401, body: ""))
    await #expect(throws: ClockifyError.unauthorized) { _ = try await c.user(priority: .user) }
}


@Test func networkErrorRefundsBudget() async throws {
    let (session, _) = StubProtocol.session(reply: .init(status: -1, body: ""))
    let gate = BudgetGate(budget: RequestBudget(), persist: { _ in })
    let c = ClockifyClient(key: { "k" }, session: session, budget: gate)
    await #expect(throws: ClockifyError.self) { _ = try await c.user(priority: .user) }
    #expect(await gate.snapshot.used(now: Date()) == 0)
}
