import Foundation

/// Configuração da integração (Ajustes › Clockify). A chave da API fica no Keychain, nunca aqui.
public struct ClockifyConfig: Codable, Sendable, Equatable {
    public var workspaceId: String?
    public var userId: String?
    public var userName: String?
    /// Antigo "início automático"; lido de arquivos antigos, não é mais usado.
    public var autoStart = true
    /// Mostrar o aviso "iniciar uma task?" quando chega um prompt num repositório sem timer.
    public var askOnPrompt = true
    /// Repositórios em que o aviso nunca aparece ("não perguntar neste projeto").
    public var mutedRepos: [String] = []
    public var idleLimit: TimeInterval = 1800
    /// Quando o início automático foi ligado; atividade anterior é ignorada.
    public var enabledSince: Date?
    public var projectForRepo: [String: String] = [:]
    /// Faixas de etiqueta por id de projeto do Clockify.
    public var windows: [String: [TagWindow]] = [:]

    public init() {}

    /// Leitura tolerante: um arquivo de versão anterior (sem os campos novos) mantém a configuração.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workspaceId = try c.decodeIfPresent(String.self, forKey: .workspaceId)
        userId = try c.decodeIfPresent(String.self, forKey: .userId)
        userName = try c.decodeIfPresent(String.self, forKey: .userName)
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? true
        mutedRepos = try c.decodeIfPresent([String].self, forKey: .mutedRepos) ?? []
        enabledSince = try c.decodeIfPresent(Date.self, forKey: .enabledSince)
        projectForRepo = try c.decodeIfPresent([String: String].self, forKey: .projectForRepo) ?? [:]
        windows = try c.decodeIfPresent([String: [TagWindow]].self, forKey: .windows) ?? [:]
        let limit = try c.decodeIfPresent(TimeInterval.self, forKey: .idleLimit) ?? 1800
        if let ask = try c.decodeIfPresent(Bool.self, forKey: .askOnPrompt) {
            askOnPrompt = ask
            idleLimit = limit
        } else {
            // Arquivo antigo: o aviso herda o liga/desliga do início automático, e o padrão de 2 h vira 30 min.
            askOnPrompt = autoStart
            idleLimit = limit == 7200 ? 1800 : limit
        }
    }
}

/// Uma gravação ainda não confirmada pelo Clockify (ex.: o resto de uma divisão quando o limite estourou).
public struct PendingWrite: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case create, update }
    public var id = UUID()
    public let kind: Kind
    public let entryId: String?
    public let draft: CKEntryDraft

    public init(kind: Kind, entryId: String?, draft: CKEntryDraft) {
        self.kind = kind
        self.entryId = entryId
        self.draft = draft
    }
}

/// Entrada automática da versão anterior (só o que a migração precisa).
public struct LegacyAutoEntry: Codable, Sendable, Equatable {
    public let id: String
    public var lastActivity: Date
    public var running: Bool

    public init(id: String, lastActivity: Date, running: Bool) {
        self.id = id
        self.lastActivity = lastActivity
        self.running = running
    }
}

/// Tudo que a integração guarda em disco (`clockify.json`).
public struct ClockifyState: Codable, Sendable, Equatable {
    public var config = ClockifyConfig()
    /// Entradas automáticas da versão anterior, fechadas no primeiro ciclo depois da atualização.
    public var autoEntries: [LegacyAutoEntry] = []
    public var workspaces: [CKWorkspace] = []
    public var projects: [CKProject] = []
    public var tags: [CKTag] = []
    public var listsFetchedAt: Date?
    public var tasks: [String: [CKTask]] = [:]
    public var tasksFetchedAt: [String: Date] = [:]
    public var weekEntries: [CKTimeEntry] = []
    /// Desde quando `weekEntries` está completo.
    public var entriesFrom: Date?
    public var entriesFetchedAt: Date?
    public var pending: [PendingWrite] = []
    /// Entradas de timers que o Clockify recusou: ficam guardadas para reenviar ou descartar, nunca somem sozinhas.
    public var rejected: [PendingWrite] = []
    public var timers: [LocalTimer] = []
    /// Avisos abertos, um por repositório.
    public var prompts: [TimerPrompt] = []
    /// Por repositório, o último timer parado.
    public var lastTimers: [String: StoppedTimer] = [:]
    /// Por repositório, quando o usuário respondeu "Agora não".
    public var snoozed: [String: Date] = [:]
    /// Aviso de um timer avulso cortado no teto.
    public var cutNotice: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        config = try c.decodeIfPresent(ClockifyConfig.self, forKey: .config) ?? ClockifyConfig()
        autoEntries = try c.decodeIfPresent([LegacyAutoEntry].self, forKey: .autoEntries) ?? []
        workspaces = try c.decodeIfPresent([CKWorkspace].self, forKey: .workspaces) ?? []
        projects = try c.decodeIfPresent([CKProject].self, forKey: .projects) ?? []
        tags = try c.decodeIfPresent([CKTag].self, forKey: .tags) ?? []
        listsFetchedAt = try c.decodeIfPresent(Date.self, forKey: .listsFetchedAt)
        tasks = try c.decodeIfPresent([String: [CKTask]].self, forKey: .tasks) ?? [:]
        tasksFetchedAt = try c.decodeIfPresent([String: Date].self, forKey: .tasksFetchedAt) ?? [:]
        weekEntries = try c.decodeIfPresent([CKTimeEntry].self, forKey: .weekEntries) ?? []
        entriesFrom = try c.decodeIfPresent(Date.self, forKey: .entriesFrom)
        entriesFetchedAt = try c.decodeIfPresent(Date.self, forKey: .entriesFetchedAt)
        pending = try c.decodeIfPresent([PendingWrite].self, forKey: .pending) ?? []
        rejected = try c.decodeIfPresent([PendingWrite].self, forKey: .rejected) ?? []
        timers = try c.decodeIfPresent([LocalTimer].self, forKey: .timers) ?? []
        prompts = try c.decodeIfPresent([TimerPrompt].self, forKey: .prompts) ?? []
        lastTimers = try c.decodeIfPresent([String: StoppedTimer].self, forKey: .lastTimers) ?? [:]
        snoozed = try c.decodeIfPresent([String: Date].self, forKey: .snoozed) ?? [:]
        cutNotice = try c.decodeIfPresent(String.self, forKey: .cutNotice)
    }
}

/// Gravações para fechar uma entrada: encaixa na grade de 15 min e divide pelas faixas de etiqueta.
/// O 1º trecho atualiza a entrada; os demais são criados. Vazio = não sobrou nada (o chamador apaga a entrada).
public func closingWrites(entry: CKTimeEntry, end: Date, windows: [TagWindow], previousEnd: Date?, nextStart: Date?,
                          calendar: Calendar) -> [PendingWrite] {
    guard let fit = fitEntry(start: entry.timeInterval.start, end: end, previousEnd: previousEnd, nextStart: nextStart,
                             calendar: calendar) else { return [] }
    let base = CKEntryDraft(entry: entry)
    return splitByWindows(start: fit.start, end: fit.end, windows: windows, calendar: calendar).enumerated().map { index, segment in
        var draft = base
        draft.start = segment.start
        draft.end = segment.end
        draft.tagIds = segmentTags(base.tagIds, segmentTag: segment.tagId, windows: windows)
        return PendingWrite(kind: index == 0 ? .update : .create, entryId: index == 0 ? entry.id : nil, draft: draft)
    }
}
