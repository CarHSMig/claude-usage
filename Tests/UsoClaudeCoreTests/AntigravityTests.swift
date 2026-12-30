import Foundation
import Testing
@testable import UsoClaudeCore

private let realFixture = #"""
{
  "status": "SUCCESS",
  "response": "Quota usage text...",
  "usage": {"input_tokens": 0, "output_tokens": 0},
  "command": {
    "name": "usage",
    "data": {
      "description": "Within each group, models share a weekly limit and a 5-hour limit.",
      "groups": [
        {
          "name": "Gemini Models",
          "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon",
          "buckets": [
            {
              "id": "gemini-weekly",
              "name": "Weekly Limit Remaining",
              "window": "weekly",
              "remaining_fraction": 0.2653307318687439,
              "reset_time": "2026-12-17T13:32:54Z",
              "description": "You have used some of your weekly limit, it will fully refresh in 5 days, 19 hours."
            },
            {
              "id": "gemini-5h",
              "name": "Five Hour Limit Remaining",
              "window": "5h",
              "remaining_fraction": 1,
              "reset_time": "2026-12-11T22:23:41Z"
            }
          ]
        },
        {
          "name": "Claude and GPT models",
          "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
          "buckets": [
            {
              "id": "3p-weekly",
              "window": "weekly",
              "remaining_fraction": 0.5,
              "reset_time": "2026-12-17T16:04:52Z"
            },
            {
              "id": "3p-5h",
              "window": "5h",
              "remaining_fraction": 1
            }
          ]
        }
      ]
    }
  }
}
"""#

@Suite("Antigravity")
struct AntigravityTests {
    @Test func parsesRealFixture() throws {
        let groups = try parseAntigravityUsage(Data(realFixture.utf8))
        #expect(groups.count == 2)

        let gemini = groups[0]
        #expect(gemini.name == "Gemini Models")
        #expect(gemini.models == ["Gemini 4 Neon", "Gemini 4 Carbon"])
        #expect(gemini.hasSession == true)
        #expect(gemini.hasWeekly == true)
        #expect(gemini.usage.session.utilization == 0)
        #expect(gemini.usage.session.resetsAt == ISO8601DateFormatter().date(from: "2026-12-11T22:23:41Z"))
        #expect(abs(gemini.usage.weekly.utilization - (1 - 0.2653307318687439) * 100) < 0.0001)
        #expect(gemini.usage.weekly.resetsAt == ISO8601DateFormatter().date(from: "2026-12-17T13:32:54Z"))

        let thirdParty = groups[1]
        #expect(thirdParty.name == "Claude and GPT models")
        #expect(thirdParty.models == ["Claude Opus 5.5", "Claude Sonnet 5.5"])
        #expect(thirdParty.hasSession == true)
        #expect(thirdParty.hasWeekly == true)
        #expect(thirdParty.usage.session.utilization == 0)
        #expect(thirdParty.usage.session.resetsAt == nil)
        #expect(thirdParty.usage.weekly.utilization == 50)
        #expect(thirdParty.usage.weekly.resetsAt == ISO8601DateFormatter().date(from: "2026-12-17T16:04:52Z"))
    }

    @Test func missingWindowBecomesZeroWithoutDateAndFlagsPresence() throws {
        let json = #"""
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Weekly Only",
                  "buckets": [
                    {"window": "weekly", "remaining_fraction": 0.2, "reset_time": "2026-12-17T13:32:54Z"}
                  ]
                },
                {
                  "name": "Session Only",
                  "buckets": [
                    {"window": "5h", "remaining_fraction": 0.4}
                  ]
                }
              ]
            }
          }
        }
        """#
        let groups = try parseAntigravityUsage(Data(json.utf8))
        #expect(groups.count == 2)

        #expect(groups[0].hasSession == false)
        #expect(groups[0].hasWeekly == true)
        #expect(groups[0].usage.session == LimitWindow(utilization: 0, resetsAt: nil))
        #expect(abs(groups[0].usage.weekly.utilization - 80) < 0.0001)

        #expect(groups[1].hasSession == true)
        #expect(groups[1].hasWeekly == false)
        #expect(abs(groups[1].usage.session.utilization - 60) < 0.0001)
        #expect(groups[1].usage.weekly == LimitWindow(utilization: 0, resetsAt: nil))
    }

    @Test func rejectsNonSuccessStatus() {
        let json = #"{"status":"ERROR","command":{"name":"usage","data":{"groups":[]}}}"#
        #expect(throws: AntigravityError.statusError("ERROR")) {
            _ = try parseAntigravityUsage(Data(json.utf8))
        }
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: AntigravityError.invalidOutput) {
            _ = try parseAntigravityUsage(Data("not json".utf8))
        }
    }

    @Test func rejectsMissingGroups() {
        let json = #"{"status":"SUCCESS","command":{"name":"usage"}}"#
        #expect(throws: AntigravityError.invalidOutput) {
            _ = try parseAntigravityUsage(Data(json.utf8))
        }
    }

    @Test func clampsOutOfRangeFractions() throws {
        let json = #"""
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Clamped",
                  "buckets": [
                    {"window": "5h", "remaining_fraction": 1.5},
                    {"window": "weekly", "remaining_fraction": -0.2}
                  ]
                }
              ]
            }
          }
        }
        """#
        let groups = try parseAntigravityUsage(Data(json.utf8))
        #expect(groups[0].usage.session.utilization == 0)
        #expect(groups[0].usage.weekly.utilization == 100)
    }

    @Test func binarySearchPathsFollowExpectedOrder() {
        let paths = antigravityBinarySearchPaths(home: "/Users/carlos")
        #expect(paths == [
            "/Users/carlos/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ])
    }

    @Test func findBinaryPicksFirstExecutable() {
        let paths = ["/a/agy", "/b/agy", "/c/agy"]
        #expect(findAntigravityBinary(paths: paths, isExecutable: { $0 == "/b/agy" || $0 == "/c/agy" }) == "/b/agy")
        #expect(findAntigravityBinary(paths: paths, isExecutable: { _ in false }) == nil)
    }

    @Test func liveSourceThrowsNotInstalledWhenBinaryMissing() async {
        let source = LiveAntigravityUsageSource(findBinary: { nil }, run: { _, _, _ in nil })
        await #expect(throws: AntigravityError.notInstalled) {
            _ = try await source.fetch()
        }
    }

    @Test func liveSourceThrowsCommandFailedWhenProcessReturnsNil() async {
        let source = LiveAntigravityUsageSource(findBinary: { "/fake/agy" }, run: { _, _, _ in nil })
        await #expect(throws: AntigravityError.commandFailed) {
            _ = try await source.fetch()
        }
    }

    @Test func liveSourceRunsUsageJsonAndParsesOutput() async throws {
        actor Capture {
            var binary: String?
            var args: [String]?
            var timeout: TimeInterval?
            func set(_ b: String, _ a: [String], _ t: TimeInterval) {
                binary = b; args = a; timeout = t
            }
        }
        let capture = Capture()
        let source = LiveAntigravityUsageSource(
            findBinary: { "/fake/agy" },
            run: { binary, args, timeout in
                await capture.set(binary, args, timeout)
                return Data(realFixture.utf8)
            },
            timeout: 30
        )
        let groups = try await source.fetch()
        #expect(groups.count == 2)
        #expect(await capture.binary == "/fake/agy")
        #expect(await capture.args == ["usage", "--json"])
        #expect(await capture.timeout == 30)
    }
}
