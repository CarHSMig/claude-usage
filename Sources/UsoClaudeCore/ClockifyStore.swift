import Foundation

/// Integração com o Clockify: lê a atividade do Claude no SQLite, decide (via `planTimers`) e grava pela API,
/// dentro do limite de pedidos. Guarda o estado em `clockify.json`.
@MainActor
public final class ClockifyStore: ObservableObject {
    @Published public private(set) var state: ClockifyState { didSet { if state != oldValue { save() } } }
    @Published public private(set) var running: CKTimeEntry?
    @Published public private(set) var message: String?
    @Published public private(set) var busy = false
    /// Pedidos feitos ao Clockify na última hora (de 30 no plano gratuito).
    @Published public private(set) var requestsUsed = 0

    private let db: HoursDB
    private let api: ClockifyAPI
    private let stateURL: URL
    private let calendar: Calendar
    private let now: () -> Date
    private let hasKey: () -> Bool
    private let budget: BudgetGate?
    private var timer: Timer?
    private var ticking = false
    private var flushing = false
    /// Depois de uma falha (sem rede, erro do Clockify), o ciclo automático espera antes de tentar de novo.
    private var backoffUntil: Date?
    private var failures = 0
    /// O aviso atual veio de um erro passageiro (some quando um ciclo dá certo); avisos de descarte ficam.
    private var messageIsTransient = false
    private static let tickInterval: TimeInterval = 10
    /// Teto de um timer avulso (sem repositório para vigiar a atividade).
    private static let looseLimit: TimeInterval = 4 * 3600
    private static let entriesMaxAge: TimeInterval = 10 * 60
    private static let listsMaxAge: TimeInterval = 86400

    public init(db: HoursDB, api: ClockifyAPI, stateURL: URL, calendar: Calendar = .current,
                now: @escaping () -> Date = Date.init, hasKey: @escaping () -> Bool, budget: BudgetGate? = nil) {
        self.budget = budget
        self.db = db
        self.api = api
        self.stateURL = stateURL
        var calendar = calendar
        calendar.firstWeekday = 2
        self.calendar = calendar
        self.now = now
        self.hasKey = hasKey
        state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(ClockifyState.self, from: $0) }
            ?? ClockifyState()
        running = state.weekEntries.first { $0.timeInterval.end == nil }
    }

    public var isConfigured: Bool { hasKey() && state.config.workspaceId != nil && state.config.userId != nil }

    /// Repositórios conhecidos das Horas de IA, para ligar cada um a um projeto do Clockify.
    public func knownRepos() -> [String] { db.knownProjects() }

    public var requestLimit: Int { 30 }

    private func refreshUsage() async {
        guard let budget else { return }
        let snapshot = await budget.snapshot
        requestsUsed = snapshot.used(now: now())
    }

    /// Chats com prompt por timer em andamento (atualizado a cada ciclo).
    @Published public private(set) var chatCounts: [UUID: Int] = [:]

    public func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { await tick() }
    }

    // MARK: Ciclo dos timers

    public func tick() async {
        guard !ticking, isConfigured, let ws = state.config.workspaceId, let user = state.config.userId else { return }
        ticking = true
        defer { ticking = false }
        // A regra é local: avisos e paradas não esperam a rede (nem o intervalo depois de uma falha).
        planLocal()
        if let backoffUntil, now() < backoffUntil { return }
        await refreshUsage()
        do { try await closeLegacyAuto(ws, user) } catch { report(error); return }
        guard await flushPending(ws) else { return }
        failures = 0
        backoffUntil = nil
        if state.pending.isEmpty, messageIsTransient { message = nil }
    }

    /// Eventos recentes: o bastante para ver o bloco de trabalho atual e contar os chats dos timers.
    private func recentActivity() -> [ActivityEvent] {
        let floor = now().addingTimeInterval(-86400)
        return db.activity(since: min(floor, state.timers.map(\.start).min() ?? floor))
    }

    private func planLocal() {
        var activity = recentActivity()
        for _ in 0..<3 {
            let input = TimerInput(now: now(), activity: activity, timers: state.timers, prompts: state.prompts,
                                   lastEnds: state.lastTimers.mapValues(\.stoppedAt), snoozed: state.snoozed,
                                   muted: Set(state.config.mutedRepos), askOnPrompt: state.config.askOnPrompt,
                                   idleLimit: state.config.idleLimit, looseLimit: Self.looseLimit)
            let actions = planTimers(input, calendar: calendar)
            var stopped = false
            for action in actions {
                switch action {
                case .touch(let id, let last):
                    if let i = state.timers.firstIndex(where: { $0.id == id }) { state.timers[i].lastActivity = last }
                case .stop(let id, let end, let cut):
                    guard let timer = state.timers.first(where: { $0.id == id }) else { break }
                    // Parada por inatividade: o instante real é a última atividade; no teto do avulso, o próprio fim.
                    finish(timer, end: end, stoppedAt: cut ? end : timer.lastActivity, activity: activity)
                    if cut { state.cutNotice = "O timer avulso \"\(timer.name)\" foi parado ao completar 4 h" }
                    stopped = true
                case .openPrompt(let prompt):
                    state.prompts.removeAll { $0.repo == prompt.repo }
                    state.prompts.append(prompt)
                case .closePrompt(let repo):
                    state.prompts.removeAll { $0.repo == repo }
                case .unsnooze(let repo):
                    state.snoozed[repo] = nil
                }
            }
            // Um timer parado pode liberar o aviso do trabalho que veio depois dele: planeja de novo.
            if !stopped { break }
            activity = recentActivity()
        }
        refreshChatCounts(activity)
    }

    private func refreshChatCounts(_ activity: [ActivityEvent]) {
        var counts: [UUID: Int] = [:]
        for timer in state.timers {
            guard let repo = timer.repo else { continue }
            counts[timer.id] = chatCount(activity, repo: repo, from: timer.start, to: .distantFuture)
        }
        if counts != chatCounts { chatCounts = counts }
    }

    /// Tira o timer da lista e põe na fila as entradas fechadas dele (uma por trecho de faixa).
    private func finish(_ timer: LocalTimer, end: Date, stoppedAt: Date, activity: [ActivityEvent]) {
        state.timers.removeAll { $0.id == timer.id }
        let windows = timer.projectId.flatMap { state.config.windows[$0] } ?? []
        let writes = timerWrites(timer: timer, end: end, windows: windows, activity: activity, calendar: calendar)
        if let repo = timer.repo {
            state.lastTimers[repo] = StoppedTimer(name: timer.name, projectId: timer.projectId, taskId: timer.taskId,
                                                  tagIds: timer.tagIds, billable: timer.billable,
                                                  end: writes.last?.draft.end ?? ceilQuarter(end, calendar: calendar),
                                                  stoppedAt: stoppedAt)
        }
        state.pending.append(contentsOf: writes)
    }

    /// Versão anterior: uma entrada automática ainda rodando no Clockify é fechada uma última vez na última atividade.
    private func closeLegacyAuto(_ ws: String, _ user: String) async throws {
        guard !state.autoEntries.isEmpty else { return }
        let legacy = state.autoEntries.filter(\.running)
        if !legacy.isEmpty {
            let current = try await api.running(workspace: ws, user: user, priority: .automatic)
            running = current
            if let entry = current, let auto = legacy.first(where: { $0.id == entry.id }) {
                running = nil
                state.autoEntries = []
                try await enqueueClose(ws, entry: entry, end: ceilQuarter(auto.lastActivity, calendar: calendar))
                return
            }
        }
        state.autoEntries = []
    }

    /// Fecha uma entrada com grade e divisão; as gravações passam pela fila (sobrevivem a limite e queda).
    private func enqueueClose(_ ws: String, entry: CKTimeEntry, end: Date) async throws {
        let windows = entry.projectId.flatMap { state.config.windows[$0] } ?? []
        let (previousEnd, nextStart) = neighbours(of: entry.timeInterval.start, excluding: entry.id)
        let writes = closingWrites(entry: entry, end: end, windows: windows, previousEnd: previousEnd, nextStart: nextStart,
                                   calendar: calendar)
        if writes.isEmpty {
            try await api.delete(workspace: ws, id: entry.id, priority: .automatic)
            state.weekEntries.removeAll { $0.id == entry.id }
            return
        }
        state.pending.append(contentsOf: writes)
        _ = await flushPending(ws)
    }

    /// Grava a fila na ordem; cada gravação só sai da fila depois de confirmada. Falso se parou num erro.
    @discardableResult
    private func flushPending(_ ws: String) async -> Bool {
        // Uma fila, um esvaziador: quem chega enquanto outro grava deixa o trabalho para ele.
        guard !flushing else { return false }
        flushing = true
        defer { flushing = false }
        while let write = state.pending.first {
            do {
                let entry: CKTimeEntry
                switch write.kind {
                case .update: entry = try await api.update(workspace: ws, id: write.entryId ?? "", write.draft, priority: .automatic)
                case .create: entry = try await api.create(workspace: ws, write.draft, priority: .automatic)
                }
                upsert(entry)
                state.pending.removeAll { $0.id == write.id }
            } catch ClockifyError.http(let status) where (400..<500).contains(status) && status != 429 {
                // Recusa definitiva (entrada apagada no site, projeto arquivado): sai da fila para não travá-la.
                state.pending.removeAll { $0.id == write.id }
                if write.kind == .create {
                    // É o único registro de um timer confirmado: fica guardada para reenviar ou descartar.
                    state.rejected.append(write)
                    message = "O Clockify recusou uma gravação (erro \(status)). Ela ficou guardada na página para reenviar ou descartar."
                } else {
                    message = "O Clockify recusou uma gravação (erro \(status)); ela foi descartada"
                }
                messageIsTransient = false
            } catch {
                report(error)
                return false
            }
        }
        return true
    }

    /// Fim da entrada anterior e início da seguinte (no cache), para não sobrepor ao arredondar.
    private func neighbours(of start: Date, excluding id: String?) -> (Date?, Date?) {
        let others = state.weekEntries.filter { $0.id != id }
        let previousEnd = others.filter { $0.timeInterval.start < start }.compactMap(\.timeInterval.end).max()
        let nextStart = others.filter { $0.timeInterval.start > start }.map(\.timeInterval.start).min()
        return (previousEnd, nextStart)
    }

    // MARK: Leituras

    private func weekStart() -> Date {
        calendar.dateInterval(of: .weekOfYear, for: now())?.start ?? calendar.startOfDay(for: now())
    }

    private func loadEntries(_ ws: String, _ user: String, from: Date, priority: RequestPriority) async throws {
        let start = min(from, weekStart())
        let list = try await api.entries(workspace: ws, user: user, from: start, to: now().addingTimeInterval(86400),
                                         priority: priority)
        state.weekEntries = list.sorted { $0.timeInterval.start > $1.timeInterval.start }
        state.entriesFrom = start
        state.entriesFetchedAt = now()
        running = list.first { $0.timeInterval.end == nil }
    }

    public func refreshEntries(force: Bool) async {
        guard isConfigured, let ws = state.config.workspaceId, let user = state.config.userId else { return }
        if !force, let fetched = state.entriesFetchedAt, now().timeIntervalSince(fetched) < Self.entriesMaxAge { return }
        await perform { try await self.loadEntries(ws, user, from: self.weekStart(), priority: force ? .user : .refresh) }
    }

    public func refreshLists(force: Bool) async {
        guard isConfigured, let ws = state.config.workspaceId else { return }
        if !force, let fetched = state.listsFetchedAt, now().timeIntervalSince(fetched) < Self.listsMaxAge { return }
        await perform {
            let priority: RequestPriority = force ? .user : .refresh
            self.state.projects = try await self.api.projects(workspace: ws, priority: priority).filter { !$0.archived }
            self.state.tags = try await self.api.tags(workspace: ws, priority: priority).filter { $0.archived != true }
            self.state.listsFetchedAt = self.now()
        }
    }

    public func tasks(for projectId: String) async -> [CKTask] {
        if let fetched = state.tasksFetchedAt[projectId], now().timeIntervalSince(fetched) < Self.listsMaxAge {
            return state.tasks[projectId] ?? []
        }
        guard let ws = state.config.workspaceId else { return [] }
        await perform {
            self.state.tasks[projectId] = try await self.api.tasks(workspace: ws, project: projectId, priority: .user)
            self.state.tasksFetchedAt[projectId] = self.now()
        }
        return state.tasks[projectId] ?? []
    }

    public func createTask(project: String, name: String) async -> CKTask? {
        guard let ws = state.config.workspaceId else { return nil }
        var created: CKTask?
        await perform {
            let task = try await self.api.createTask(workspace: ws, project: project, name: name, priority: .user)
            self.state.tasks[project, default: []].append(task)
            created = task
        }
        return created
    }

    /// Confere a chave: grava usuário e workspace, e carrega workspaces, projetos e etiquetas.
    public func testConnection() async -> Result<CKUser, ClockifyError> {
        busy = true
        defer { busy = false }
        do {
            let user = try await api.user(priority: .user)
            state.config.userId = user.id
            state.config.userName = user.name
            if state.config.workspaceId == nil { state.config.workspaceId = user.activeWorkspace }
            state.workspaces = try await api.workspaces(priority: .user)
            message = nil
            await refreshLists(force: true)
            return .success(user)
        } catch let error as ClockifyError {
            report(error)
            return .failure(error)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    public func updateConfig(_ change: (inout ClockifyConfig) -> Void) {
        var config = state.config
        change(&config)
        if config.workspaceId != state.config.workspaceId, state.config.workspaceId != nil {
            state.projects = []
            state.tags = []
            state.tasks = [:]
            state.weekEntries = []
            state.entriesFrom = nil
            state.listsFetchedAt = nil
        }
        state.config = config
    }

    /// Esquece a conta (ao remover a chave).
    public func disconnect() {
        state = ClockifyState()
        running = nil
        message = nil
    }

    // MARK: Ações do usuário

    /// Rascunho do aviso de um repositório: projeto do vínculo e etiqueta da faixa do início.
    public func promptDefaults(repo: String) -> CKEntryDraft {
        let start = promptStart(repo)
        let project = state.config.projectForRepo[repo]
        let tag = project.flatMap { windowTag(at: start, windows: state.config.windows[$0] ?? [], calendar: calendar) }
        return CKEntryDraft(start: start, end: nil, description: "", projectId: project, taskId: nil,
                            tagIds: tag.map { [$0] } ?? [], billable: false)
    }

    private func promptStart(_ repo: String) -> Date {
        let at = state.prompts.first { $0.repo == repo }?.promptAt ?? now()
        return timerStart(promptAt: at, previousEnd: state.lastTimers[repo]?.end, calendar: calendar)
    }

    /// "Iniciar" no aviso: cria o timer do repositório com início na hora do prompt. Não fala com a rede.
    public func confirmPrompt(repo: String, draft: CKEntryDraft) {
        guard let prompt = state.prompts.first(where: { $0.repo == repo }),
              !state.timers.contains(where: { $0.repo == repo }) else { return }
        let typed = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
        addTimer(repo: repo, name: typed.isEmpty ? (prompt.branch ?? repo) : typed, projectId: draft.projectId,
                 taskId: draft.taskId, tagIds: draft.tagIds, billable: draft.billable, start: promptStart(repo),
                 lastActivity: prompt.promptAt)
    }

    /// "Retomar" no aviso: timer novo com os dados do último timer parado do repositório.
    public func resumePrompt(repo: String) {
        guard let prompt = state.prompts.first(where: { $0.repo == repo }), let last = state.lastTimers[repo],
              !state.timers.contains(where: { $0.repo == repo }) else { return }
        addTimer(repo: repo, name: last.name, projectId: last.projectId, taskId: last.taskId, tagIds: last.tagIds,
                 billable: last.billable, start: promptStart(repo), lastActivity: prompt.promptAt)
    }

    private func addTimer(repo: String?, name: String, projectId: String?, taskId: String?, tagIds: [String], billable: Bool,
                          start: Date, lastActivity: Date) {
        let windows = projectId.flatMap { state.config.windows[$0] } ?? []
        let tags = segmentTags(tagIds, segmentTag: windowTag(at: start, windows: windows, calendar: calendar), windows: windows)
        state.timers.append(LocalTimer(repo: repo, name: name, projectId: projectId, taskId: taskId, tagIds: tags,
                                       billable: billable, start: start, lastActivity: lastActivity))
        if let repo {
            state.prompts.removeAll { $0.repo == repo }
            state.snoozed[repo] = nil
        }
        refreshChatCounts(recentActivity())
    }

    /// "Agora não": fecha o aviso e não pergunta de novo neste bloco de trabalho.
    public func dismissPrompt(repo: String) {
        state.prompts.removeAll { $0.repo == repo }
        state.snoozed[repo] = now()
    }

    /// "Não perguntar neste projeto": o aviso deixa de aparecer para o repositório (reversível nos Ajustes).
    public func muteRepo(_ repo: String) {
        state.prompts.removeAll { $0.repo == repo }
        state.snoozed[repo] = nil
        if !state.config.mutedRepos.contains(repo) { state.config.mutedRepos.append(repo) }
    }

    public func unmuteRepo(_ repo: String) {
        state.config.mutedRepos.removeAll { $0 == repo }
    }

    /// "Iniciar" pela página. Projeto ligado a exatamente um repositório: o timer é daquele repositório (segue a
    /// atividade dele). Senão é um timer avulso: só um por vez, parado ao completar 4 h.
    public func startTimer(_ draft: CKEntryDraft) async {
        let repos = draft.projectId.map { id in state.config.projectForRepo.filter { $0.value == id }.keys.sorted() } ?? []
        let repo = repos.count == 1 ? repos[0] : nil
        if state.timers.contains(where: { $0.repo == repo }) {
            message = repo.map { "Já existe um timer em andamento em \($0)" } ?? "Já existe um timer avulso em andamento"
            messageIsTransient = true
            return
        }
        let start = repo.map { timerStart(promptAt: now(), previousEnd: state.lastTimers[$0]?.end, calendar: calendar) }
            ?? floorQuarter(now(), calendar: calendar)
        addTimer(repo: repo, name: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
                 projectId: draft.projectId, taskId: draft.taskId, tagIds: draft.tagIds, billable: draft.billable,
                 start: start, lastActivity: now())
    }

    /// "Parar": o fim é agora (arredondado para cima) e a entrada fechada sobe para o Clockify.
    public func stopTimer(id: UUID) async {
        guard let timer = state.timers.first(where: { $0.id == id }) else { return }
        let activity = recentActivity()
        finish(timer, end: now(), stoppedAt: now(), activity: activity)
        refreshChatCounts(activity)
        guard let ws = state.config.workspaceId else { return }
        busy = true
        defer { busy = false }
        if await flushPending(ws), state.pending.isEmpty, messageIsTransient { message = nil }
        await refreshUsage()
    }

    /// Edita um timer em andamento (nome, projeto, task, etiquetas). Só local.
    public func updateTimer(id: UUID, _ change: (inout LocalTimer) -> Void) {
        guard let i = state.timers.firstIndex(where: { $0.id == id }) else { return }
        change(&state.timers[i])
    }

    /// Chats que já receberam prompt durante o timer.
    public func liveChatCount(_ timer: LocalTimer) -> Int { chatCounts[timer.id] ?? 0 }

    /// Entradas de timers já parados que ainda não subiram para o Clockify.
    public var waiting: [CKEntryDraft] { state.pending.filter { $0.kind == .create }.map(\.draft) }

    public func dismissCutNotice() { state.cutNotice = nil }

    /// Reenvia uma entrada que o Clockify recusou (depois de o usuário corrigir a causa no site, por exemplo).
    public func retryRejected(id: UUID) async {
        guard let ws = state.config.workspaceId, let write = state.rejected.first(where: { $0.id == id }) else { return }
        state.rejected.removeAll { $0.id == id }
        state.pending.append(write)
        if state.rejected.isEmpty { message = nil }
        busy = true
        defer { busy = false }
        await flushPending(ws)
        await refreshUsage()
    }

    public func discardRejected(id: UUID) {
        state.rejected.removeAll { $0.id == id }
        if state.rejected.isEmpty, !messageIsTransient { message = nil }
    }

    /// Salva (ou lança, com `entryId == nil`) uma entrada pelo app: grade de 15 min e divisão por faixas.
    public func save(entryId: String?, _ draft: CKEntryDraft) async {
        guard let ws = state.config.workspaceId else { return }
        await perform {
            guard let end = draft.end else {
                guard let entryId else { return }
                let entry = try await self.api.update(workspace: ws, id: entryId, draft, priority: .user)
                self.upsert(entry)
                if self.running?.id == entryId { self.running = entry }
                return
            }
            let entry: CKTimeEntry
            if let entryId {
                entry = CKTimeEntry(id: entryId, description: draft.description, projectId: draft.projectId, taskId: draft.taskId,
                                    tagIds: draft.tagIds, billable: draft.billable, timeInterval: CKInterval(start: draft.start, end: end))
                if self.running?.id == entryId { self.running = nil }
            } else {
                // Lançamento: cria já encaixado e dividido.
                let windows = draft.projectId.flatMap { self.state.config.windows[$0] } ?? []
                let (previousEnd, nextStart) = self.neighbours(of: draft.start, excluding: nil)
                guard let fit = fitEntry(start: draft.start, end: end, previousEnd: previousEnd, nextStart: nextStart,
                                         calendar: self.calendar) else { return }
                let writes = splitByWindows(start: fit.start, end: fit.end, windows: windows, calendar: self.calendar).map { segment in
                    var d = draft
                    d.start = segment.start
                    d.end = segment.end
                    d.tagIds = segmentTags(draft.tagIds, segmentTag: segment.tagId, windows: windows)
                    return PendingWrite(kind: .create, entryId: nil, draft: d)
                }
                self.state.pending.append(contentsOf: writes)
                _ = await self.flushPending(ws)
                return
            }
            try await self.enqueueClose(ws, entry: entry, end: end)
        }
    }

    public func delete(entryId: String) async {
        guard let ws = state.config.workspaceId else { return }
        await perform {
            try await self.api.delete(workspace: ws, id: entryId, priority: .user)
            self.state.weekEntries.removeAll { $0.id == entryId }
            if self.running?.id == entryId { self.running = nil }
        }
    }

    public func continueEntry(_ entry: CKTimeEntry) async {
        var d = CKEntryDraft(entry: entry)
        d.description = stripChatSuffix(d.description)
        d.end = nil
        await startTimer(d)
    }

    // MARK: Apoio

    private func upsert(_ entry: CKTimeEntry) {
        state.weekEntries.removeAll { $0.id == entry.id }
        state.weekEntries.append(entry)
        state.weekEntries.sort { $0.timeInterval.start > $1.timeInterval.start }
    }

    private func perform(_ work: @MainActor () async throws -> Void) async {
        busy = true
        defer { busy = false }
        defer { Task { await self.refreshUsage() } }
        do {
            try await work()
            if state.pending.isEmpty, messageIsTransient { message = nil }
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        let limited: Bool = if case ClockifyError.rateLimited = error { true }
            else if case ClockifyError.budgetExhausted = error { true } else { false }
        if !limited {
            // 1, 2, 4… até 5 min entre tentativas automáticas, para não gastar o limite num erro que se repete.
            failures += 1
            backoffUntil = now().addingTimeInterval(min(300, 60 * pow(2, Double(failures - 1))))
        }
        messageIsTransient = true
        guard let error = error as? ClockifyError else {
            message = "Erro ao falar com o Clockify"
            return
        }
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        clock.timeZone = calendar.timeZone
        switch error {
        case .rateLimited(let until), .budgetExhausted(let until):
            message = until.map { "Limite do Clockify atingido, volta às \(clock.string(from: $0))" } ?? "Limite do Clockify atingido"
        case .noKey: message = "Configure a chave da API nos Ajustes"
        case .unauthorized: message = "O Clockify recusou a chave da API"
        case .network: message = "Sem conexão com o Clockify"
        case .http(let status): message = "O Clockify respondeu com erro \(status)"
        case .decoding: message = "Resposta inesperada do Clockify"
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }
}
