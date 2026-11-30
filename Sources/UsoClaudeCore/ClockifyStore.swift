import Foundation

/// Integração com o Clockify: lê a atividade do Claude no SQLite, decide (via `planClockify`) e grava pela API,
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
    private static let memoLifetime: TimeInterval = 15 * 60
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

    public func isAuto(_ entryId: String) -> AutoEntry? { state.autoEntries.first { $0.id == entryId } }

    public func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { await tick() }
    }

    // MARK: Ciclo automático

    public func tick() async {
        guard !ticking, isConfigured, let ws = state.config.workspaceId, let user = state.config.userId else { return }
        if let backoffUntil, now() < backoffUntil { return }
        ticking = true
        defer { ticking = false }
        await refreshUsage()
        guard await flushPending(ws) else { return }
        guard let enabledSince = state.config.enabledSince else { return }
        var runningState = currentRunningState()
        var input = engineInput(running: runningState, enabledSince: enabledSince)
        for _ in 0..<3 {
            var actions = planClockify(input, config: engineConfig(enabledSince), calendar: calendar)
            if !state.config.autoStart {
                // Desligado: nada novo é criado; só a entrada automática que já roda continua sendo acompanhada.
                actions = actions.filter { if case .touch = $0 { true } else if case .close = $0 { true } else { false } }
            }
            var replan = false
            for action in actions {
                do {
                    switch action {
                    case .checkRunning:
                        runningState = try await checkRunning(ws, user)
                        replan = true
                    case .loadEntries(let from):
                        try await loadEntries(ws, user, from: from, priority: .automatic)
                        replan = true
                    case .start(let plan):
                        guard runningState == .none else { break }
                        let entry = try await api.create(workspace: ws, draft(plan), priority: .automatic)
                        upsert(entry)
                        running = entry
                        state.autoEntries.append(AutoEntry(id: entry.id, task: plan.task, start: plan.start,
                                                           lastActivity: plan.lastActivity, sessionIds: plan.sessionIds, running: true))
                        runningState = .own(entry.id)
                    case .createClosed(let plan):
                        let entry = try await api.create(workspace: ws, draft(plan), priority: .automatic)
                        upsert(entry)
                        state.cursors[plan.task] = plan.lastActivity
                    case .touch(let id, let last, let sessions):
                        if let i = state.autoEntries.firstIndex(where: { $0.id == id }) {
                            state.autoEntries[i].lastActivity = last
                            state.autoEntries[i].sessionIds = sessions
                        }
                    case .close(let id, let end):
                        try await closeAuto(ws, user, id: id, end: end)
                        runningState = currentRunningState()
                        replan = true
                    case .advanceCursor(let task, let to):
                        state.cursors[task] = to
                    }
                } catch {
                    report(error)
                    return
                }
            }
            input = engineInput(running: runningState, enabledSince: enabledSince)
            if !replan { break }
        }
        // Ciclo sem erro: a história anterior ao piso já foi processada e não precisa ser relida.
        let floor = clockifyActivityFloor(input, config: engineConfig(enabledSince))
        state.activityFloor = max(state.activityFloor ?? floor, floor)
        failures = 0
        backoffUntil = nil
        if state.pending.isEmpty, messageIsTransient { message = nil }
    }

    private func currentRunningState() -> RunningState {
        if let auto = state.autoEntries.first(where: \.running) { return .own(auto.id) }
        return .unknown
    }

    private func engineConfig(_ enabledSince: Date) -> EngineConfig {
        EngineConfig(enabledSince: enabledSince, idleLimit: state.config.idleLimit,
                     projectForRepo: state.config.projectForRepo, windows: state.config.windows)
    }

    private func engineInput(running: RunningState, enabledSince: Date) -> EngineInput {
        let since = max(enabledSince, now().addingTimeInterval(-7 * 86400), state.activityFloor ?? enabledSince)
        let activity = db.activity(since: since).compactMap { event -> (task: TaskKey, event: ActivityEvent)? in
            guard let repo = event.project else { return nil }
            return (TaskKey(repo: repo, branch: event.branch), event)
        }
        return EngineInput(now: now(), activity: activity, autoEntries: state.autoEntries, cursors: state.cursors,
                           running: running, knownEntries: state.weekEntries, entriesCoverFrom: state.entriesFrom,
                           entriesFetchedAt: state.entriesFetchedAt)
    }

    private func draft(_ plan: EntryPlan) -> CKEntryDraft {
        CKEntryDraft(start: plan.start, end: plan.end, description: plan.description, projectId: plan.projectId,
                     taskId: nil, tagIds: plan.tagIds, billable: false)
    }

    /// "Há algum timer rodando?" — se da última vez havia um do usuário, não pergunta de novo por 15 min.
    private func checkRunning(_ ws: String, _ user: String) async throws -> RunningState {
        let t = now()
        if let memo = state.runningMemo, memo.other, t.timeIntervalSince(memo.at) < Self.memoLifetime { return .other }
        let wasOther = state.runningMemo?.other == true
        let entry = try await api.running(workspace: ws, user: user, priority: .automatic)
        running = entry
        let result: RunningState = entry.map { e in isAuto(e.id) != nil ? .own(e.id) : .other } ?? .none
        state.runningMemo = RunningMemo(other: result == .other, at: t)
        // O timer do usuário acabou de parar: relê as entradas para o novo início não sobrepor o dele.
        if wasOther, result == .none { try await loadEntries(ws, user, from: weekStart(), priority: .automatic) }
        return result
    }

    private func closeAuto(_ ws: String, _ user: String, id: String, end: Date) async throws {
        guard let index = state.autoEntries.firstIndex(where: { $0.id == id }) else { return }
        let current = try await api.running(workspace: ws, user: user, priority: .automatic)
        guard let entry = current, entry.id == id else {
            // Parada ou apagada no site: a releitura das entradas decide o que fazer.
            running = current
            try await loadEntries(ws, user, from: weekStart(), priority: .automatic)
            if state.autoEntries.first(where: { $0.id == id })?.running == true {
                state.autoEntries[index].running = false
                state.cursors[state.autoEntries[index].task] = end
            }
            return
        }
        state.autoEntries[index].running = false
        state.cursors[state.autoEntries[index].task] = end
        running = nil
        try await enqueueClose(ws, entry: entry, end: end)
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
                // Recusa definitiva (entrada apagada no site, projeto arquivado): descarta para não travar a fila.
                state.pending.removeAll { $0.id == write.id }
                message = "O Clockify recusou uma gravação (erro \(status)); ela foi descartada"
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
        try await reconcileAutoEntries(ws, list: list, coveredFrom: start)
    }

    /// Entradas automáticas paradas no site são arredondadas e divididas; as apagadas liberam a tarefa.
    private func reconcileAutoEntries(_ ws: String, list: [CKTimeEntry], coveredFrom: Date) async throws {
        for auto in state.autoEntries where auto.running {
            if let entry = list.first(where: { $0.id == auto.id }) {
                guard let end = entry.timeInterval.end else { continue }
                if let i = state.autoEntries.firstIndex(where: { $0.id == auto.id }) { state.autoEntries[i].running = false }
                state.cursors[auto.task] = end
                let writes = closingWrites(entry: entry, end: end,
                                           windows: entry.projectId.flatMap { state.config.windows[$0] } ?? [],
                                           previousEnd: nil, nextStart: nil, calendar: calendar)
                if writes.count == 1, writes[0].draft == CKEntryDraft(entry: entry) { continue }
                state.pending.append(contentsOf: writes)
            } else if auto.start >= coveredFrom {
                state.autoEntries.removeAll { $0.id == auto.id }
                state.cursors[auto.task] = now()
            }
        }
        _ = await flushPending(ws)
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
            if state.config.autoStart, state.config.enabledSince == nil { state.config.enabledSince = now() }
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
        let wasOn = config.autoStart
        change(&config)
        // Ligado agora (ou pela primeira vez): a atividade do período desligado não vira entrada.
        if config.autoStart, !wasOn || config.enabledSince == nil {
            config.enabledSince = now()
            state.activityFloor = nil
        }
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

    public func startTimer(_ draft: CKEntryDraft) async {
        guard let ws = state.config.workspaceId else { return }
        if running != nil { await stopRunning() }
        await perform {
            var d = draft
            let previousEnd = self.state.weekEntries.compactMap(\.timeInterval.end).filter { $0 > d.start.addingTimeInterval(-86400) }.max()
            d.start = fitEntry(start: d.start, end: d.start, previousEnd: previousEnd, nextStart: nil, calendar: self.calendar)?.start ?? d.start
            d.end = nil
            let windows = d.projectId.flatMap { self.state.config.windows[$0] } ?? []
            d.tagIds = segmentTags(d.tagIds, segmentTag: windowTag(at: d.start, windows: windows, calendar: self.calendar), windows: windows)
            let entry = try await self.api.create(workspace: ws, d, priority: .user)
            self.upsert(entry)
            self.running = entry
            self.state.runningMemo = nil
        }
    }

    public func stopRunning() async {
        guard let ws = state.config.workspaceId, let user = state.config.userId, let cached = running else { return }
        await perform {
            // Lê a versão atual antes de gravar: o PUT substitui a entrada inteira e apagaria edições feitas no site.
            let fresh = try await self.api.running(workspace: ws, user: user, priority: .user)
            guard let entry = fresh, entry.id == cached.id else {
                self.running = fresh
                try await self.loadEntries(ws, user, from: self.weekStart(), priority: .user)
                return
            }
            let end = self.now()
            if let i = self.state.autoEntries.firstIndex(where: { $0.id == entry.id }) {
                self.state.autoEntries[i].running = false
                self.state.cursors[self.state.autoEntries[i].task] = ceilQuarter(end, calendar: self.calendar)
            }
            self.running = nil
            self.state.runningMemo = nil
            try await self.enqueueClose(ws, entry: entry, end: end)
        }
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
                if let i = self.state.autoEntries.firstIndex(where: { $0.id == entryId }), self.state.autoEntries[i].running {
                    self.state.autoEntries[i].running = false
                    self.state.cursors[self.state.autoEntries[i].task] = end
                }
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
            if let auto = self.isAuto(entryId) {
                self.state.autoEntries.removeAll { $0.id == entryId }
                self.state.cursors[auto.task] = self.now()
            }
        }
    }

    public func continueEntry(_ entry: CKTimeEntry) async {
        var d = CKEntryDraft(entry: entry)
        d.start = now()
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
            if state.pending.isEmpty { message = nil }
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
