import Foundation

/// Configuração da integração (Ajustes › Clockify). A chave da API fica no Keychain, nunca aqui.
public struct ClockifyConfig: Codable, Sendable, Equatable {
    public var workspaceId: String?
    public var userId: String?
    public var userName: String?
    public var autoStart = true
    public var idleLimit: TimeInterval = 7200
    /// Quando o início automático foi ligado; atividade anterior é ignorada.
    public var enabledSince: Date?
    public var projectForRepo: [String: String] = [:]
    /// Faixas de etiqueta por id de projeto do Clockify.
    public var windows: [String: [TagWindow]] = [:]

    public init() {}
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

public struct RunningMemo: Codable, Sendable, Equatable {
    public let other: Bool
    public let at: Date

    public init(other: Bool, at: Date) {
        self.other = other
        self.at = at
    }
}

/// Tudo que a integração guarda em disco (`clockify.json`).
public struct ClockifyState: Codable, Sendable, Equatable {
    public var config = ClockifyConfig()
    public var autoEntries: [AutoEntry] = []
    public var cursors: [TaskKey: Date] = [:]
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
    public var runningMemo: RunningMemo?
    public var pending: [PendingWrite] = []
    /// Atividade anterior a este ponto já foi processada (o ciclo só lê eventos a partir daqui).
    public var activityFloor: Date?

    public init() {}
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
