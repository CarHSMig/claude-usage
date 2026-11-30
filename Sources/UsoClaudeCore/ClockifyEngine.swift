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

    public init(now: Date, activity: [(task: TaskKey, event: ActivityEvent)], autoEntries: [AutoEntry],
                cursors: [TaskKey: Date], running: RunningState, knownEntries: [CKTimeEntry], entriesCoverFrom: Date?) {
        self.now = now
        self.activity = activity
        self.autoEntries = autoEntries
        self.cursors = cursors
        self.running = running
        self.knownEntries = knownEntries
        self.entriesCoverFrom = entriesCoverFrom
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
}

/// Decide o que fazer no Clockify a partir da atividade do Claude. Função pura: não fala com a rede.
public func planClockify(_ input: EngineInput, config: EngineConfig, calendar: Calendar) -> [EngineAction] {
    var actions: [EngineAction] = []
    let byTask = Dictionary(grouping: input.activity, by: \.task)
    let runningAuto = input.autoEntries.filter(\.running)
    let runningTasks = Set(runningAuto.map(\.task))

    // 1. Entradas automáticas rodando: acompanham a atividade da própria tarefa e param depois da folga.
    for auto in runningAuto {
        let events = (byTask[auto.task] ?? []).map(\.event).filter { $0.ts >= auto.start && $0.ts >= config.enabledSince }
        let last = max(auto.lastActivity, events.map(\.ts).max() ?? auto.lastActivity)
        let sessions = auto.sessionIds.union(events.map(\.sessionId))
        if last != auto.lastActivity || sessions != auto.sessionIds {
            actions.append(.touch(id: auto.id, lastActivity: last, sessionIds: sessions))
        }
        if input.now.timeIntervalSince(last) > config.idleLimit {
            actions.append(.close(id: auto.id, end: ceilQuarter(last, calendar: calendar)))
        }
    }

    // 2. Blocos de trabalho das demais tarefas, cada um começando num prompt.
    var ended: [Block] = []
    var ongoing: [Block] = []
    for (task, items) in byTask where !runningTasks.contains(task) {
        let cut = max(config.enabledSince, input.cursors[task] ?? config.enabledSince)
        let events = items.map(\.event).filter { $0.ts >= cut }.sorted { $0.ts < $1.ts }
        var i = 0
        while i < events.count {
            guard let first = events[i...].firstIndex(where: { $0.event == "UserPromptSubmit" }) else { break }
            var j = first
            while j + 1 < events.count, events[j + 1].ts.timeIntervalSince(events[j].ts) <= config.idleLimit { j += 1 }
            let block = Block(task: task, start: events[first].ts, end: events[j].ts,
                              sessions: Set(events[first...j].map(\.sessionId)))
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
    if let earliest = ended.map(\.start).min() {
        if input.entriesCoverFrom.map({ $0 > earliest }) ?? true {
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
            let previousEnd = occupied.filter { $0.start <= latest.start }.map(\.end).max()
            if let fit = fitEntry(start: latest.start, end: latest.start, previousEnd: previousEnd, nextStart: nil,
                                  calendar: calendar) {
                actions.append(.start(plan(latest, start: fit.start, end: nil)))
            }
        case .own, .other:
            break
        }
    }
    return actions
}
