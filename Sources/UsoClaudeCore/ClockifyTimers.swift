import Foundation

/// Timer do app: conta o tempo de um repositório (ou avulso) e só vira entrada do Clockify ao parar.
public struct LocalTimer: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Repositório cuja atividade mantém o timer vivo; nil = timer avulso, iniciado pela página.
    public var repo: String?
    /// Nome da task, sem o sufixo de chats.
    public var name: String
    public var projectId: String?
    public var taskId: String?
    public var tagIds: [String]
    public var billable: Bool
    /// Início já na grade de 15 min.
    public var start: Date
    public var lastActivity: Date

    public init(id: UUID = UUID(), repo: String?, name: String, projectId: String?, taskId: String?, tagIds: [String],
                billable: Bool, start: Date, lastActivity: Date) {
        self.id = id
        self.repo = repo
        self.name = name
        self.projectId = projectId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billable = billable
        self.start = start
        self.lastActivity = lastActivity
    }
}

/// O último timer parado de um repositório: serve para retomar e para o próximo não começar antes do fim dele.
public struct StoppedTimer: Codable, Sendable, Equatable {
    public var name: String
    public var projectId: String?
    public var taskId: String?
    public var tagIds: [String]
    public var billable: Bool
    /// Fim gravado no Clockify (na grade de 15 min); o próximo timer do repositório não começa antes dele.
    public var end: Date
    /// Instante real da parada (última atividade, ou o clique em "Parar"); prompts depois dele reabrem o aviso.
    public var stoppedAt: Date

    public init(name: String, projectId: String?, taskId: String?, tagIds: [String], billable: Bool, end: Date,
                stoppedAt: Date? = nil) {
        self.name = name
        self.projectId = projectId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billable = billable
        self.end = end
        self.stoppedAt = stoppedAt ?? end
    }
}

/// Aviso aberto na tela: "iniciar uma task?" para um repositório.
public struct TimerPrompt: Codable, Sendable, Equatable, Identifiable {
    public let repo: String
    public let branch: String?
    /// Hora do prompt que abriu o aviso; vira o início do timer.
    public let promptAt: Date

    public var id: String { repo }

    public init(repo: String, branch: String?, promptAt: Date) {
        self.repo = repo
        self.branch = branch
        self.promptAt = promptAt
    }
}

// MARK: Regra

public struct TimerInput: Sendable {
    public var now: Date
    /// Eventos de hook; os de pasta ainda sem projeto resolvido são ignorados.
    public var activity: [ActivityEvent]
    public var timers: [LocalTimer]
    public var prompts: [TimerPrompt]
    /// Por repositório, o instante real em que o último timer parou.
    public var lastEnds: [String: Date]
    public var snoozed: [String: Date]
    public var muted: Set<String>
    public var askOnPrompt: Bool
    public var idleLimit: TimeInterval
    /// Teto de um timer avulso (sem repositório).
    public var looseLimit: TimeInterval

    public init(now: Date, activity: [ActivityEvent], timers: [LocalTimer], prompts: [TimerPrompt], lastEnds: [String: Date],
                snoozed: [String: Date], muted: Set<String>, askOnPrompt: Bool, idleLimit: TimeInterval,
                looseLimit: TimeInterval) {
        self.now = now
        self.activity = activity
        self.timers = timers
        self.prompts = prompts
        self.lastEnds = lastEnds
        self.snoozed = snoozed
        self.muted = muted
        self.askOnPrompt = askOnPrompt
        self.idleLimit = idleLimit
        self.looseLimit = looseLimit
    }
}

public enum TimerAction: Equatable, Sendable {
    case touch(id: UUID, lastActivity: Date)
    /// `cut`: timer avulso parado por bater o teto.
    case stop(id: UUID, end: Date, cut: Bool)
    case openPrompt(TimerPrompt)
    case closePrompt(repo: String)
    case unsnooze(repo: String)
}

/// Decide o que fazer com timers e avisos a partir da atividade do Claude. Função pura: não fala com a rede.
public func planTimers(_ input: TimerInput, calendar: Calendar) -> [TimerAction] {
    var actions: [TimerAction] = []
    var byRepo: [String: [ActivityEvent]] = [:]
    for event in input.activity { if let repo = event.project { byRepo[repo, default: []].append(event) } }
    for repo in byRepo.keys { byRepo[repo]?.sort { $0.ts < $1.ts } }

    // 1. Timers: seguem a atividade do próprio repositório e param no primeiro buraco maior que o limite.
    var running = Set<String>()
    var stoppedAt: [String: Date] = [:]
    for timer in input.timers {
        guard let repo = timer.repo else {
            if input.now.timeIntervalSince(timer.start) >= input.looseLimit {
                actions.append(.stop(id: timer.id, end: timer.start.addingTimeInterval(input.looseLimit), cut: true))
            }
            continue
        }
        var last = timer.lastActivity
        var gap = false
        for event in byRepo[repo] ?? [] where event.ts > timer.lastActivity {
            if event.ts.timeIntervalSince(last) > input.idleLimit { gap = true; break }
            last = event.ts
        }
        if last != timer.lastActivity { actions.append(.touch(id: timer.id, lastActivity: last)) }
        if gap || input.now.timeIntervalSince(last) > input.idleLimit {
            actions.append(.stop(id: timer.id, end: ceilQuarter(last, calendar: calendar), cut: false))
            stoppedAt[repo] = last
        } else {
            running.insert(repo)
        }
    }

    // 2. Avisos dos repositórios sem timer.
    let repos = Set(byRepo.keys).union(input.prompts.map(\.repo)).union(input.snoozed.keys).sorted()
    for repo in repos where !running.contains(repo) {
        // Bloco atual: a sequência final de eventos sem buraco maior que o limite, ainda viva agora.
        let events = (byRepo[repo] ?? []).filter { e in stoppedAt[repo].map { e.ts > $0 } ?? true }
        var block: ArraySlice<ActivityEvent> = []
        if let last = events.last, input.now.timeIntervalSince(last.ts) <= input.idleLimit {
            var first = events.count - 1
            while first > 0, events[first].ts.timeIntervalSince(events[first - 1].ts) <= input.idleLimit { first -= 1 }
            block = events[first...]
        }
        let blockStart = block.first?.ts

        var snoozed = false
        if let at = input.snoozed[repo] {
            if let blockStart, at >= blockStart { snoozed = true } else { actions.append(.unsnooze(repo: repo)) }
        }
        let allowed = input.askOnPrompt && !input.muted.contains(repo) && !snoozed
        var hasPrompt = false
        if let current = input.prompts.first(where: { $0.repo == repo }) {
            // Some se o bloco acabou, se era de um bloco anterior ou se o aviso deixou de valer para o repositório.
            if let blockStart, current.promptAt >= blockStart, allowed { hasPrompt = true }
            else { actions.append(.closePrompt(repo: repo)) }
        }
        guard allowed, !hasPrompt else { continue }
        // Só um prompt recente abre o aviso: trabalho antigo sem aviso (app fechado, aviso desligado) não vira
        // um timer retroativo de horas.
        let after = stoppedAt[repo] ?? input.lastEnds[repo]
        let recent = input.now.addingTimeInterval(-input.idleLimit)
        if let prompt = block.first(where: { e in
            e.event == "UserPromptSubmit" && e.ts >= recent && (after.map { e.ts > $0 } ?? true)
        }) {
            actions.append(.openPrompt(TimerPrompt(repo: repo, branch: prompt.branch, promptAt: prompt.ts)))
        }
    }
    return actions
}

// MARK: Entrada que sobe para o Clockify

/// Chats distintos que receberam ao menos um prompt do repositório em [from, to).
/// Chat aberto sem prompt, ou só com eventos de ferramenta, não conta.
public func chatCount(_ activity: [ActivityEvent], repo: String, from: Date, to: Date) -> Int {
    Set(activity.filter { $0.project == repo && $0.event == "UserPromptSubmit" && $0.ts >= from && $0.ts < to }
        .map(\.sessionId)).count
}

/// Descrição no formato fixo: "Nome · 3 chats", "Nome · 1 chat"; sem sufixo quando não há contagem.
public func entryDescription(name: String, chats: Int?) -> String {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let chats, chats > 0 else { return name }
    let suffix = "\(chats) \(chats == 1 ? "chat" : "chats")"
    return name.isEmpty ? suffix : "\(name) · \(suffix)"
}

/// Início na grade: a hora do prompt para baixo, nunca antes do fim do timer anterior do repositório.
public func timerStart(promptAt: Date, previousEnd: Date?, calendar: Calendar) -> Date {
    let start = floorQuarter(promptAt, calendar: calendar)
    guard let previousEnd, previousEnd > start else { return start }
    return ceilQuarter(previousEnd, calendar: calendar)
}

/// Gravações para subir um timer parado: uma entrada fechada por trecho de faixa, cada uma com a etiqueta
/// e a contagem de chats do seu trecho. Timers de outros repositórios não cortam esta entrada.
public func timerWrites(timer: LocalTimer, end: Date, windows: [TagWindow], activity: [ActivityEvent],
                        calendar: Calendar) -> [PendingWrite] {
    guard let fit = fitEntry(start: timer.start, end: end, previousEnd: nil, nextStart: nil, calendar: calendar) else { return [] }
    return splitByWindows(start: fit.start, end: fit.end, windows: windows, calendar: calendar).map { segment in
        let chats = timer.repo.map { chatCount(activity, repo: $0, from: segment.start, to: segment.end) }
        let draft = CKEntryDraft(start: segment.start, end: segment.end,
                                 description: entryDescription(name: timer.name, chats: chats),
                                 projectId: timer.projectId, taskId: timer.taskId,
                                 tagIds: segmentTags(timer.tagIds, segmentTag: segment.tagId, windows: windows),
                                 billable: timer.billable)
        return PendingWrite(kind: .create, entryId: nil, draft: draft)
    }
}

/// Tira o sufixo de chats de uma descrição já gravada ("Nome · 3 chats" → "Nome"), para continuar a entrada.
public func stripChatSuffix(_ description: String) -> String {
    description.replacingOccurrences(of: #" · \d+ chats?$"#, with: "", options: .regularExpression)
}
