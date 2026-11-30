import Foundation
import Testing
@testable import UsoClaudeCore

private func write(_ text: String, to url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}

@Test func readsBranchFromRepo() {
    let repo = tempDir()
    write("ref: refs/heads/5806-ajuste\n", to: repo.appendingPathComponent(".git/HEAD"))
    let sub = repo.appendingPathComponent("Sources/App")
    try! FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    #expect(readGitBranch(cwd: sub.path) == "5806-ajuste")
}

@Test func readsBranchFromWorktree() {
    let root = tempDir()
    let main = root.appendingPathComponent("main")
    write("ref: refs/heads/main\n", to: main.appendingPathComponent(".git/HEAD"))
    write("ref: refs/heads/feat/x\n", to: main.appendingPathComponent(".git/worktrees/w1/HEAD"))
    let wt = root.appendingPathComponent("w1")
    write("gitdir: ../main/.git/worktrees/w1\n", to: wt.appendingPathComponent(".git"))
    #expect(readGitBranch(cwd: wt.path) == "feat/x")
    let abs = root.appendingPathComponent("w2")
    write("gitdir: \(main.path)/.git/worktrees/w1\n", to: abs.appendingPathComponent(".git"))
    #expect(readGitBranch(cwd: abs.path) == "feat/x")
}

@Test func detachedHeadIsShortHash() {
    let repo = tempDir()
    write("1db9d6e0123456789abcdef0123456789abcdef0\n", to: repo.appendingPathComponent(".git/HEAD"))
    #expect(readGitBranch(cwd: repo.path) == "1db9d6e")
}

@Test func noGitIsNil() {
    #expect(readGitBranch(cwd: tempDir().path) == nil)
    #expect(readGitBranch(cwd: "/caminho/que/nao/existe") == nil)
}

@Test func branchRoundTripsInEventLine() {
    var e = HookEvent(ts: Date(timeIntervalSince1970: 1_793_000_000), event: "UserPromptSubmit", sessionId: "s",
                      cwd: "/p", transcriptPath: nil, toolName: nil, notificationType: nil)
    e.branch = "b"
    #expect(decodeEventLine(encodeEventLine(e).dropLast())?.branch == "b")
    let old = #"{"ts":"2026-11-30T12:00:00.000Z","event":"Stop","session_id":"s","cwd":"/p"}"#
    let decoded = decodeEventLine(Data(old.utf8))
    #expect(decoded != nil && decoded?.branch == nil)
}

@Test func activityReturnsBranchAndCwd() throws {
    let db = try HoursDB(url: tempDir().appendingPathComponent("db.sqlite"))
    let base = Date(timeIntervalSince1970: 1_793_000_000)
    let withCwd = HookEvent(ts: base, event: "UserPromptSubmit", sessionId: "s1", cwd: "/r", transcriptPath: nil,
                            toolName: nil, notificationType: nil, branch: "feat")
    let noCwd = HookEvent(ts: base.addingTimeInterval(1), event: "Stop", sessionId: "s1", cwd: nil, transcriptPath: nil,
                          toolName: nil, notificationType: nil)
    db.insertEvents([withCwd, noCwd], account: "a")
    #expect(db.activity(since: base.addingTimeInterval(-10))
            == [ActivityEvent(ts: base, event: "UserPromptSubmit", sessionId: "s1", cwd: "/r", branch: "feat")])
    #expect(db.activity(since: base.addingTimeInterval(1)).isEmpty)
    #expect(db.events(session: "s1").first?.branch == "feat")
}
