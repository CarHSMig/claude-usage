import Foundation
import Testing
@testable import UsoClaudeCore

/// `clockify.json` como a versão anterior gravava (sem timers, avisos nem `askOnPrompt`).
private func oldJSON(idleLimit: Int, autoStart: Bool = true) -> String {
    """
    {"config":{"workspaceId":"w","userId":"u","userName":"Carlos","autoStart":\(autoStart),"idleLimit":\(idleLimit),
    "enabledSince":1000,"projectForRepo":{"proteo":"p1"},"windows":{}},
    "autoEntries":[{"id":"e1","task":{"repo":"proteo","branch":"main"},"start":2000,"lastActivity":3000,
    "sessionIds":["s1"],"running":true}],
    "cursors":[],"workspaces":[],"projects":[],"tags":[],"tasks":{},"tasksFetchedAt":{},"weekEntries":[],"pending":[]}
    """
}

@Suite struct ClockifyStateTests {
    @Test func arquivoAntigoMantemAConfiguracao() throws {
        let state = try JSONDecoder().decode(ClockifyState.self, from: Data(oldJSON(idleLimit: 7200).utf8))
        #expect(state.config.workspaceId == "w")
        #expect(state.config.projectForRepo == ["proteo": "p1"])
        #expect(state.config.askOnPrompt)
        #expect(state.config.mutedRepos.isEmpty)
        #expect(state.config.idleLimit == 1800)
        #expect(state.autoEntries.map(\.id) == ["e1"])
        #expect(state.autoEntries.first?.lastActivity == Date(timeIntervalSinceReferenceDate: 3000))
        #expect(state.autoEntries.first?.running == true)
        #expect(state.timers.isEmpty && state.prompts.isEmpty && state.lastTimers.isEmpty)
    }

    @Test func limiteEscolhidoPeloUsuarioFica() throws {
        let state = try JSONDecoder().decode(ClockifyState.self, from: Data(oldJSON(idleLimit: 3600).utf8))
        #expect(state.config.idleLimit == 3600)
    }

    @Test func inicioAutomaticoDesligadoDesligaOAviso() throws {
        let state = try JSONDecoder().decode(ClockifyState.self, from: Data(oldJSON(idleLimit: 7200, autoStart: false).utf8))
        #expect(!state.config.askOnPrompt)
    }

    @Test func estadoNovoVaiEVolta() throws {
        var state = ClockifyState()
        let at = Date(timeIntervalSinceReferenceDate: 5000)
        state.config.mutedRepos = ["pessoal"]
        state.config.idleLimit = 2700
        state.timers = [LocalTimer(repo: "proteo", name: "Relatório", projectId: "p1", taskId: nil, tagIds: ["com"],
                                   billable: false, start: at, lastActivity: at)]
        state.prompts = [TimerPrompt(repo: "usage", branch: "main", promptAt: at)]
        state.lastTimers = ["proteo": StoppedTimer(name: "Antes", projectId: "p1", taskId: nil, tagIds: [], billable: false, end: at)]
        state.snoozed = ["x": at]
        let back = try JSONDecoder().decode(ClockifyState.self, from: JSONEncoder().encode(state))
        #expect(back == state)
    }
}
