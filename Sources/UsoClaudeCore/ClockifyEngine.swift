import Foundation

/// Uma tarefa do Claude: repositório + branch (a branch vira a descrição da entrada).
public struct TaskKey: Hashable, Codable, Sendable {
    public let repo: String
    public let branch: String?

    public init(repo: String, branch: String?) {
        self.repo = repo
        self.branch = branch
    }

    public var title: String { branch ?? repo }
}

/// Entrada que o app criou sozinho (só estas entram na parada automática).
public struct AutoEntry: Codable, Sendable, Equatable {
    public let id: String
    public let task: TaskKey
    public var start: Date
    public var lastActivity: Date
    public var sessionIds: Set<String>
    public var running: Bool

    public init(id: String, task: TaskKey, start: Date, lastActivity: Date, sessionIds: Set<String>, running: Bool) {
        self.id = id
        self.task = task
        self.start = start
        self.lastActivity = lastActivity
        self.sessionIds = sessionIds
        self.running = running
    }
}

/// O que se sabe do timer em andamento no Clockify.
public enum RunningState: Sendable, Equatable {
    case unknown, none, own(String), other
}

public struct EngineConfig: Sendable {
    public var enabledSince: Date
    public var idleLimit: TimeInterval
    public var projectForRepo: [String: String]
    /// Faixas de etiqueta por id de projeto do Clockify.
    public var windows: [String: [TagWindow]]

    public init(enabledSince: Date, idleLimit: TimeInterval, projectForRepo: [String: String], windows: [String: [TagWindow]]) {
        self.enabledSince = enabledSince
        self.idleLimit = idleLimit
        self.projectForRepo = projectForRepo
        self.windows = windows
    }
}

public struct EngineInput: Sendable {
    public var now: Date
    public var activity: [(task: TaskKey, event: ActivityEvent)]
    public var autoEntries: [AutoEntry]
    /// Por tarefa, até onde a atividade já foi consumida (fim da última entrada, ou quando ela sumiu).
    public var cursors: [TaskKey: Date]
    public var running: RunningState
    /// Entradas do usuário conhecidas (cache), para não sobrepor.
    public var knownEntries: [CKTimeEntry]
    /// Desde quando o cache de entradas é completo (nil = nada carregado).
    public var entriesCoverFrom: Date?
    /// Quando o cache foi lido; só vale para recuperar blocos que terminaram antes disso.
    public var entriesFetchedAt: Date?

    public init(now: Date, activity: [(task: TaskKey, event: ActivityEvent)], autoEntries: [AutoEntry],
                cursors: [TaskKey: Date], running: RunningState, knownEntries: [CKTimeEntry], entriesCoverFrom: Date?,
                entriesFetchedAt: Date? = .distantFuture) {
        self.now = now
        self.activity = activity
        self.autoEntries = autoEntries
        self.cursors = cursors
        self.running = running
        self.knownEntries = knownEntries
        self.entriesCoverFrom = entriesCoverFrom
        self.entriesFetchedAt = entriesFetchedAt
    }
}

public struct EntryPlan: Equatable, Sendable {
    public let task: TaskKey
    public let start: Date
    public let end: Date?
    public let description: String
    public let projectId: String?
    public let tagIds: [String]
    public let sessionIds: Set<String>
    public let lastActivity: Date

    public init(task: TaskKey, start: Date, end: Date?, description: String, projectId: String?, tagIds: [String],
                sessionIds: Set<String>, lastActivity: Date) {
        self.task = task
        self.start = start
        self.end = end
        self.description = description
        self.projectId = projectId
        self.tagIds = tagIds
        self.sessionIds = sessionIds
        self.lastActivity = lastActivity
    }
}

public enum EngineAction: Equatable, Sendable {
    case checkRunning
    case loadEntries(from: Date)
    case start(EntryPlan)
    case createClosed(EntryPlan)
    case touch(id: String, lastActivity: Date, sessionIds: Set<String>)
    case close(id: String, end: Date)
    case advanceCursor(TaskKey, to: Date)
}

private struct Block {
    let task: TaskKey
    let start: Date
    let end: Date
    let sessions: Set<String>
    /// Último prompt do bloco (sinal de que se está trabalhando, não só uma ferramenta terminando).
    let lastPrompt: Date
}

/// Decide o que fazer no Clockify a partir da atividade do Claude. Função pura: não fala com a rede.
public func planClockify(_ input: EngineInput, config: EngineConfig, calendar: Calendar) -> [EngineAction] {
    var actions: [EngineAction] = []
    let byTask = Dictionary(grouping: input.activity, by: \.task)
    let runningAuto = input.autoEntries.filter(\.running)
    let runningTasks = Set(runningAuto.map(\.task))

    // 1. Entradas automáticas rodando: acompanham a atividade da própria tarefa e param depois da folga.
    for auto in runningAuto {
        let events = (byTask[auto.task] ?? []).map(\.event)
            .filter { $0.ts > auto.lastActivity && $0.ts >= config.enabledSince }.sorted { $0.ts < $1.ts }
        // Anda a partir da última atividade conhecida e para na primeira folga maior que o limite
        // (ex.: o app ficou fechado e o trabalho do dia seguinte não pode esticar esta entrada).
        var last = auto.lastActivity
        var sessions = auto.sessionIds
        var gap = false
        for event in events {
            if event.ts.timeIntervalSince(last) > config.idleLimit { gap = true; break }
            last = event.ts
            sessions.insert(event.sessionId)
        }
        if last != auto.lastActivity || sessions != auto.sessionIds {
            actions.append(.touch(id: auto.id, lastActivity: last, sessionIds: sessions))
        }
        if gap || input.now.timeIntervalSince(last) > config.idleLimit {
            actions.append(.close(id: auto.id, end: ceilQuarter(last, calendar: calendar)))
        }
    }

    // 2. Blocos de trabalho das demais tarefas, cada um começando num prompt.
    var ended: [Block] = []
    var ongoing: [Block] = []
    for (task, items) in byTask where !runningTasks.contains(task) {
        let cursor = input.cursors[task]
        // O evento exatamente no cursor já foi consumido.
        let events = items.map(\.event)
            .filter { e in e.ts >= config.enabledSince && (cursor.map { e.ts > $0 } ?? true) }
            .sorted { $0.ts < $1.ts }
        var i = 0
        while i < events.count {
            guard let first = events[i...].firstIndex(where: { $0.event == "UserPromptSubmit" }) else { break }
            var j = first
            while j + 1 < events.count, events[j + 1].ts.timeIntervalSince(events[j].ts) <= config.idleLimit { j += 1 }
            let block = Block(task: task, start: events[first].ts, end: events[j].ts,
                              sessions: Set(events[first...j].map(\.sessionId)),
                              lastPrompt: events[first...j].last { $0.event == "UserPromptSubmit" }?.ts ?? events[first].ts)
            if input.now.timeIntervalSince(block.end) > config.idleLimit { ended.append(block) } else { ongoing.append(block) }
            i = j + 1
        }
    }

    func plan(_ block: Block, start: Date, end: Date?) -> EntryPlan {
        let project = config.projectForRepo[block.task.repo]
        let tag = project.flatMap { windowTag(at: start, windows: config.windows[$0] ?? [], calendar: calendar) }
        return EntryPlan(task: block.task, start: start, end: end, description: block.task.title, projectId: project,
                         tagIds: tag.map { [$0] } ?? [], sessionIds: block.sessions, lastActivity: block.end)
    }

    var occupied = input.knownEntries.map { DateInterval(start: $0.timeInterval.start,
                                                         end: max($0.timeInterval.start, $0.timeInterval.end ?? input.now)) }

    // 3. Blocos encerrados (o app estava fechado ou outro timer rodava): entradas fechadas, sem sobrepor nada.
    if let earliest = ended.map(\.start).min(), let latestEnd = ended.map(\.end).max() {
        // O cache só vale se foi lido depois do trabalho a recuperar (o usuário pode ter lançado à mão no site).
        let stale = input.entriesFetchedAt.map { $0 < latestEnd } ?? true
        if stale || (input.entriesCoverFrom.map({ $0 > earliest }) ?? true) {
            actions.append(.loadEntries(from: earliest))
        } else {
            for block in ended.sorted(by: { $0.start < $1.start }) {
                let overlaps = occupied.contains { $0.start < block.end && $0.end > block.start }
                let previousEnd = occupied.filter { $0.start <= block.start }.map(\.end).max()
                let nextStart = occupied.filter { $0.start >= block.end }.map(\.start).min()
                if !overlaps, let fit = fitEntry(start: block.start, end: block.end, previousEnd: previousEnd,
                                                 nextStart: nextStart, calendar: calendar) {
                    actions.append(.createClosed(plan(block, start: fit.start, end: fit.end)))
                    occupied.append(DateInterval(start: fit.start, end: fit.end))
                } else {
                    actions.append(.advanceCursor(block.task, to: block.end))
                }
            }
        }
    }

    // 4. Início: só um timer por vez, o da tarefa com a atividade mais recente.
    if runningAuto.isEmpty, let latest = ongoing.max(by: { $0.end < $1.end }) {
        switch input.running {
        case .unknown:
            actions.append(.checkRunning)
        case .none:
            // Não começa antes do fim de nenhuma entrada já encerrada. Se uma entrada terminou no meio do bloco,
            // só inicia com um prompt depois dela (senão o trabalho já foi todo registrado por ela).
            let previousEnd = occupied.filter { $0.start <= input.now }.map(\.end).filter { $0 <= input.now }.max()
            let promptAfter = previousEnd.map { latest.start >= $0 || latest.lastPrompt >= $0 } ?? true
            if promptAfter, let fit = fitEntry(start: latest.start, end: latest.start, previousEnd: previousEnd, nextStart: nil,
                                               calendar: calendar) {
                actions.append(.start(plan(latest, start: fit.start, end: nil)))
            } else {
                actions.append(.advanceCursor(latest.task, to: latest.end))
            }
        case .own, .other:
            break
        }
    }
    return actions
}

/// Até onde a atividade já não importa: blocos encerrados antes disso já viraram entrada ou foram pulados.
/// O store só lê eventos a partir daqui (e só avança este ponto depois de um ciclo sem erro).
public func clockifyActivityFloor(_ input: EngineInput, config: EngineConfig) -> Date {
    var floor = input.now.addingTimeInterval(-config.idleLimit)
    for auto in input.autoEntries where auto.running { floor = min(floor, auto.lastActivity) }
    let byTask = Dictionary(grouping: input.activity, by: \.task)
    for (task, items) in byTask {
        let cursor = input.cursors[task]
        let events = items.map(\.event).filter { e in cursor.map { e.ts > $0 } ?? true }.sorted { $0.ts < $1.ts }
        // Início do bloco em andamento (a sequência sem folga maior que o limite que chega até agora).
        guard let last = events.last, input.now.timeIntervalSince(last.ts) <= config.idleLimit else { continue }
        var start = last.ts
        for event in events.reversed() {
            if start.timeIntervalSince(event.ts) > config.idleLimit { break }
            start = event.ts
        }
        floor = min(floor, start)
    }
    return max(floor, config.enabledSince)
}
