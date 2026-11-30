import Foundation

public struct CKUser: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let activeWorkspace: String

    public init(id: String, name: String, activeWorkspace: String) {
        self.id = id
        self.name = name
        self.activeWorkspace = activeWorkspace
    }
}

public struct CKWorkspace: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct CKProject: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let color: String?
    public let archived: Bool

    public init(id: String, name: String, color: String? = nil, archived: Bool = false) {
        self.id = id
        self.name = name
        self.color = color
        self.archived = archived
    }
}

public struct CKTask: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let projectId: String
    public let status: String?

    public init(id: String, name: String, projectId: String, status: String? = nil) {
        self.id = id
        self.name = name
        self.projectId = projectId
        self.status = status
    }
}

public struct CKTag: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let archived: Bool?

    public init(id: String, name: String, archived: Bool? = false) {
        self.id = id
        self.name = name
        self.archived = archived
    }
}

public struct CKInterval: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date?

    public init(start: Date, end: Date?) {
        self.start = start
        self.end = end
    }
}

public struct CKTimeEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var description: String?
    public var projectId: String?
    public var taskId: String?
    public var tagIds: [String]?
    public var billable: Bool?
    public var timeInterval: CKInterval

    public init(id: String, description: String?, projectId: String?, taskId: String?, tagIds: [String]?,
                billable: Bool?, timeInterval: CKInterval) {
        self.id = id
        self.description = description
        self.projectId = projectId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billable = billable
        self.timeInterval = timeInterval
    }
}

/// Corpo de criação/edição. O PUT do Clockify substitui a entrada inteira: todo update manda todos os campos.
public struct CKEntryDraft: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date?
    public var description: String
    public var projectId: String?
    public var taskId: String?
    public var tagIds: [String]
    public var billable: Bool

    public init(start: Date, end: Date?, description: String, projectId: String?, taskId: String?,
                tagIds: [String], billable: Bool) {
        self.start = start
        self.end = end
        self.description = description
        self.projectId = projectId
        self.taskId = taskId
        self.tagIds = tagIds
        self.billable = billable
    }

    public init(entry: CKTimeEntry) {
        self.init(start: entry.timeInterval.start, end: entry.timeInterval.end, description: entry.description ?? "",
                  projectId: entry.projectId, taskId: entry.taskId, tagIds: entry.tagIds ?? [],
                  billable: entry.billable ?? false)
    }
}

/// Datas da API: `yyyy-MM-ddTHH:mm:ssZ` em UTC (a leitura aceita também frações de segundo).
public enum ClockifyCoding {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(format(date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let text = try c.decode(String.self)
            guard let date = parse(text) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "data inválida: \(text)")
            }
            return date
        }
        return decoder
    }

    public static func format(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fraction.date(from: text)
    }
}
