import Foundation
import Testing
@testable import UsoClaudeCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    c.firstWeekday = 2
    return c
}()
/// 30/11/2026 é uma segunda-feira.
private func t(_ h: Int, _ m: Int, day: Int = 30) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
}
private func ev(_ ts: Date, _ event: String = "UserPromptSubmit", repo: String? = "proteo", session: String = "s1",
                branch: String? = "main") -> ActivityEvent {
    ActivityEvent(ts: ts, event: event, sessionId: session, cwd: "/p/\(repo ?? "x")", branch: branch, project: repo)
}
private func timer(_ repo: String? = "proteo", start: Date, last: Date, id: UUID = UUID()) -> LocalTimer {
    LocalTimer(id: id, repo: repo, name: "Relatório", projectId: "p1", taskId: nil, tagIds: [], billable: false,
               start: start, lastActivity: last)
}
private func input(now: Date, _ activity: [ActivityEvent], timers: [LocalTimer] = [], prompts: [TimerPrompt] = [],
                   lastEnds: [String: Date] = [:], snoozed: [String: Date] = [:], muted: Set<String> = [],
                   ask: Bool = true) -> TimerInput {
    TimerInput(now: now, activity: activity, timers: timers, prompts: prompts, lastEnds: lastEnds, snoozed: snoozed,
               muted: muted, askOnPrompt: ask, idleLimit: 1800, looseLimit: 14400)
}
private func plan(_ i: TimerInput) -> [TimerAction] { planTimers(i, calendar: cal) }
private func open(_ repo: String, _ at: Date) -> TimerAction { .openPrompt(TimerPrompt(repo: repo, branch: "main", promptAt: at)) }

@Suite struct ClockifyTimersTests {
    // MARK: Aviso

    @Test func promptSemTimerAbreAviso() {
        #expect(plan(input(now: t(16, 3), [ev(t(16, 2))])) == [open("proteo", t(16, 2))])
    }

    @Test func doisChatsDoMesmoProjetoUmAviso() {
        let acts = plan(input(now: t(16, 5), [ev(t(16, 2)), ev(t(16, 4), session: "s2")]))
        #expect(acts == [open("proteo", t(16, 2))])
    }

    @Test func projetosDiferentesUmAvisoCadaUm() {
        let acts = plan(input(now: t(16, 16), [ev(t(16, 0)), ev(t(16, 15), repo: "usage")]))
        #expect(acts == [open("proteo", t(16, 0)), open("usage", t(16, 15))])
    }

    @Test func comTimerRodandoNaoPergunta() {
        let id = UUID()
        let acts = plan(input(now: t(16, 21), [ev(t(16, 20))], timers: [timer(start: t(16, 0), last: t(16, 10), id: id)]))
        #expect(acts == [.touch(id: id, lastActivity: t(16, 20))])
    }

    @Test func avisoAbertoNaoRepete() {
        let acts = plan(input(now: t(16, 6), [ev(t(16, 2)), ev(t(16, 5))],
                              prompts: [TimerPrompt(repo: "proteo", branch: "main", promptAt: t(16, 2))]))
        #expect(acts.isEmpty)
    }

    @Test func promptAntigoNaoAbre() {
        #expect(plan(input(now: t(16, 0), [ev(t(14, 0))])).isEmpty)
    }

    @Test func soFerramentaNaoAbre() {
        #expect(plan(input(now: t(16, 3), [ev(t(16, 2), "PostToolUse")])).isEmpty)
    }

    @Test func eventoSemProjetoEIgnorado() {
        #expect(plan(input(now: t(16, 3), [ev(t(16, 2), repo: nil)])).isEmpty)
    }

    @Test func desligadoOuCaladoNaoAbre() {
        #expect(plan(input(now: t(16, 3), [ev(t(16, 2))], ask: false)).isEmpty)
        #expect(plan(input(now: t(16, 3), [ev(t(16, 2))], muted: ["proteo"])).isEmpty)
    }

    @Test func agoraNaoSilenciaOBloco() {
        let acts = plan(input(now: t(16, 21), [ev(t(16, 2)), ev(t(16, 20))], snoozed: ["proteo": t(16, 5)]))
        #expect(acts.isEmpty)
    }

    @Test func silencioAcabaDepoisDoBuraco() {
        let acts = plan(input(now: t(17, 1), [ev(t(16, 2)), ev(t(17, 0))], snoozed: ["proteo": t(16, 5)]))
        #expect(acts == [.unsnooze(repo: "proteo"), open("proteo", t(17, 0))])
    }

    @Test func retomadaSoComPromptDepoisDoFim() {
        let ends = ["proteo": t(16, 30)]
        #expect(plan(input(now: t(16, 36), [ev(t(16, 20)), ev(t(16, 35), "PostToolUse")], lastEnds: ends)).isEmpty)
        let acts = plan(input(now: t(16, 41), [ev(t(16, 20)), ev(t(16, 40))], lastEnds: ends))
        #expect(acts == [open("proteo", t(16, 40))])
    }

    @Test func avisoSemRespostaSome() {
        let acts = plan(input(now: t(16, 31), [ev(t(16, 0))],
                              prompts: [TimerPrompt(repo: "proteo", branch: "main", promptAt: t(16, 0))]))
        #expect(acts == [.closePrompt(repo: "proteo")])
    }

    @Test func avisoDeBlocoAntigoETrocado() {
        let acts = plan(input(now: t(18, 1), [ev(t(16, 0)), ev(t(18, 0))],
                              prompts: [TimerPrompt(repo: "proteo", branch: "main", promptAt: t(16, 0))]))
        #expect(acts == [.closePrompt(repo: "proteo"), open("proteo", t(18, 0))])
    }

    @Test func avisoNaoVoltaMaisQueOLimite() {
        // Trabalho contínuo desde as 9:00 sem aviso (app fechado): ao abrir às 15:00, só conta o prompt recente.
        var events = [ev(t(9, 0))]
        for minute in stride(from: 20, through: 340, by: 20) { events.append(ev(t(9 + minute / 60, minute % 60), "PostToolUse")) }
        events.append(ev(t(14, 45)))
        #expect(plan(input(now: t(15, 0), events)) == [open("proteo", t(14, 45))])
    }

    @Test func descricaoSemNomeNaoComecaComSeparador() {
        #expect(entryDescription(name: "", chats: 2) == "2 chats")
        #expect(entryDescription(name: "  ", chats: nil) == "")
    }

    // MARK: Timers

    @Test func timerParaNaUltimaAtividade() {
        let id = UUID()
        let acts = plan(input(now: t(16, 41), [], timers: [timer(start: t(16, 0), last: t(16, 10), id: id)]))
        #expect(acts == [.stop(id: id, end: t(16, 15), cut: false)])
    }

    @Test func ferramentaMantemTimerVivo() {
        let id = UUID()
        let acts = plan(input(now: t(16, 45), [ev(t(16, 30), "PostToolUse")], timers: [timer(start: t(16, 0), last: t(16, 10), id: id)]))
        #expect(acts == [.touch(id: id, lastActivity: t(16, 30))])
    }

    @Test func appFechadoParaNoPrimeiroBuraco() {
        let id = UUID()
        let acts = plan(input(now: t(18, 1), [ev(t(16, 20), "PostToolUse"), ev(t(18, 0))],
                              timers: [timer(start: t(16, 0), last: t(16, 10), id: id)]))
        #expect(acts == [.touch(id: id, lastActivity: t(16, 20)), .stop(id: id, end: t(16, 30), cut: false),
                         open("proteo", t(18, 0))])
    }

    @Test func outroProjetoNaoMantemVivo() {
        let id = UUID()
        let acts = plan(input(now: t(16, 41), [ev(t(16, 40), "PostToolUse", repo: "usage")],
                              timers: [timer(start: t(16, 0), last: t(16, 10), id: id)]))
        #expect(acts == [.stop(id: id, end: t(16, 15), cut: false)])
    }

    @Test func avulsoParaNoTeto() {
        let id = UUID()
        let acts = plan(input(now: t(16, 0), [], timers: [timer(nil, start: t(12, 0), last: t(12, 0), id: id)]))
        #expect(acts == [.stop(id: id, end: t(16, 0), cut: true)])
    }

    @Test func avulsoNaoSegueAtividade() {
        #expect(plan(input(now: t(15, 50), [], timers: [timer(nil, start: t(15, 0), last: t(15, 0))])).isEmpty)
    }

    // MARK: Entrada que sobe

    @Test func contaSoChatsComPrompt() {
        let activity = [ev(t(16, 5), session: "s1"), ev(t(16, 6), "PostToolUse", session: "s2"),
                        ev(t(16, 7), repo: "usage", session: "s3"), ev(t(17, 30), session: "s4"), ev(t(16, 20), session: "s1")]
        #expect(chatCount(activity, repo: "proteo", from: t(16, 0), to: t(17, 0)) == 1)
    }

    @Test func descricaoComSufixo() {
        #expect(entryDescription(name: "Relatório", chats: 3) == "Relatório · 3 chats")
        #expect(entryDescription(name: "Relatório", chats: 1) == "Relatório · 1 chat")
        #expect(entryDescription(name: "Relatório", chats: 0) == "Relatório")
        #expect(entryDescription(name: "Relatório", chats: nil) == "Relatório")
    }

    @Test func inicioNaoVoltaAntesDoAnterior() {
        #expect(timerStart(promptAt: t(11, 5), previousEnd: t(11, 0), calendar: cal) == t(11, 0))
        #expect(timerStart(promptAt: t(11, 5), previousEnd: t(11, 15), calendar: cal) == t(11, 15))
        #expect(timerStart(promptAt: t(11, 5), previousEnd: nil, calendar: cal) == t(11, 0))
    }

    @Test func entradaSimples() {
        let writes = timerWrites(timer: timer(start: t(16, 0), last: t(16, 40)), end: t(16, 40), windows: [],
                                 activity: [ev(t(16, 2)), ev(t(16, 20), session: "s2")], calendar: cal)
        #expect(writes.count == 1)
        #expect(writes.first?.kind == .create && writes.first?.entryId == nil)
        #expect(writes.first?.draft == CKEntryDraft(start: t(16, 0), end: t(16, 45), description: "Relatório · 2 chats",
                                                    projectId: "p1", taskId: nil, tagIds: [], billable: false))
    }

    @Test func divideNaFaixaComContagemPorTrecho() {
        let windows = [TagWindow(startMinute: 8 * 60, endMinute: 18 * 60, tagId: "com"),
                       TagWindow(startMinute: 18 * 60, endMinute: 22 * 60, tagId: "ext")]
        var tm = timer(start: t(17, 0), last: t(18, 50))
        tm.tagIds = ["com", "urgente"]
        let activity = [ev(t(17, 10)), ev(t(17, 40), session: "s2"), ev(t(18, 20))]
        let writes = timerWrites(timer: tm, end: t(19, 0), windows: windows, activity: activity, calendar: cal)
        #expect(writes.map(\.draft.start) == [t(17, 0), t(18, 0)])
        #expect(writes.map(\.draft.end) == [t(18, 0), t(19, 0)])
        #expect(writes.map { Set($0.draft.tagIds) } == [["com", "urgente"], ["ext", "urgente"]])
        #expect(writes.map(\.draft.description) == ["Relatório · 2 chats", "Relatório · 1 chat"])
        #expect(writes.allSatisfy { $0.kind == .create })
    }

    @Test func atravessaMeiaNoite() {
        let writes = timerWrites(timer: timer(start: t(23, 30), last: t(0, 20, day: 31)), end: t(0, 20, day: 31), windows: [],
                                 activity: [ev(t(23, 31))], calendar: cal)
        #expect(writes.map(\.draft.start) == [t(23, 30)])
        #expect(writes.map(\.draft.end) == [t(0, 30, day: 31)])
    }

    @Test func avulsoSemSufixo() {
        let writes = timerWrites(timer: timer(nil, start: t(12, 0), last: t(12, 0)), end: t(13, 0), windows: [],
                                 activity: [ev(t(12, 5))], calendar: cal)
        #expect(writes.map(\.draft.description) == ["Relatório"])
    }

    @Test func minimoDeQuinzeMinutos() {
        let writes = timerWrites(timer: timer(start: t(16, 0), last: t(16, 0)), end: t(16, 0), windows: [], activity: [],
                                 calendar: cal)
        #expect(writes.map(\.draft.end) == [t(16, 15)])
    }
}
