import Foundation

/// Retrato do uso gravado pelo app a cada atualização (`status.json`), lido pelo CLI `uso-claude` e pelo widget.
public struct StatusSnapshot: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let label: String
        /// % usado da sessão e da semana; `nil` sem leitura.
        public let session: Int?
        public let weekly: Int?
        public let sessionResetsAt: Date?
        public let exhaustsAt: Date?

        public init(label: String, session: Int?, weekly: Int?, sessionResetsAt: Date?, exhaustsAt: Date?) {
            self.label = label
            self.session = session
            self.weekly = weekly
            self.sessionResetsAt = sessionResetsAt
            self.exhaustsAt = exhaustsAt
        }
    }

    public let generatedAt: Date
    public let recommended: String?
    public let accounts: [Entry]

    public init(generatedAt: Date, recommended: String?, accounts: [Entry]) {
        self.generatedAt = generatedAt
        self.recommended = recommended
        self.accounts = accounts
    }

    public static var file: URL { DataPaths.root.appendingPathComponent("status.json") }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> StatusSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(StatusSnapshot.self, from: data)
    }

    public func write(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }

    public static func load(from url: URL = file) -> StatusSnapshot? {
        (try? Data(contentsOf: url)).flatMap { try? decode($0) }
    }
}

/// Texto do CLI: a conta indicada e uma linha por conta. Sem retrato ou com retrato de mais de 15 min, avisa e devolve 1.
public func statusText(_ snapshot: StatusSnapshot?, now: Date, calendar: Calendar = .current) -> (text: String, exitCode: Int32) {
    guard let snapshot, now.timeIntervalSince(snapshot.generatedAt) <= 15 * 60 else {
        return ("sem dados recentes (abra o Uso Claude)", 1)
    }
    var lines: [String] = []
    if let pick = snapshot.recommended, let entry = snapshot.accounts.first(where: { $0.label == pick }), let session = entry.session {
        lines.append("Use \(pick) (\(100 - session)% livre)")
    }
    for entry in snapshot.accounts {
        guard let session = entry.session, let weekly = entry.weekly else {
            lines.append("\(entry.label): sem leitura")
            continue
        }
        var line = "\(entry.label): sessão \(session)% · semana \(weekly)%"
        if let end = entry.exhaustsAt { line += " · acaba ~\(clockText(end, calendar: calendar))" }
        lines.append(line)
    }
    return (lines.joined(separator: "\n"), 0)
}

extension UsageStore {
    /// Retrato atual, uma entrada por coluna (pastas no mesmo login aparecem juntas).
    public func statusSnapshot(now: Date = Date()) -> StatusSnapshot {
        let entries = columns.map { group -> StatusSnapshot.Entry in
            let main = representative(of: group)
            let name = group.map(\.label).joined(separator: " + ")
            if case .ok(let usage, _)? = states[main] {
                return .init(label: name, session: displayPercent(usage.session.utilization),
                             weekly: displayPercent(usage.weekly.utilization), sessionResetsAt: usage.session.resetsAt,
                             exhaustsAt: sessionExhaustion(for: main, now: now))
            }
            return .init(label: name, session: nil, weekly: nil, sessionResetsAt: nil, exhaustsAt: nil)
        }
        return StatusSnapshot(generatedAt: now, recommended: recommendedLabel.map { columnName(containing: $0) }, accounts: entries)
    }
}

/// O que o CLI imprime (saída padrão e de erro) e o código de saída.
public struct CLIOutput: Equatable, Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public init(stdout: String, stderr: String, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }
}

/// Modos do `uso-claude`: sem argumento (resumo), `--json` e `recomendada`. Os três recusam retrato ausente
/// ou com mais de 15 min com a mesma mensagem e saída 1, para uma automação nunca agir sobre números velhos.
public func cliOutput(arguments: [String], snapshot: StatusSnapshot?, now: Date) -> CLIOutput {
    let summary = statusText(snapshot, now: now)
    guard arguments.count <= 1, [nil, "--json", "recomendada"].contains(arguments.first) else {
        return CLIOutput(stdout: "", stderr: "uso: uso-claude [--json | recomendada]\n", exitCode: 2)
    }
    guard summary.exitCode == 0, let snapshot else {
        return CLIOutput(stdout: "", stderr: summary.text + "\n", exitCode: 1)
    }
    switch arguments.first {
    case "--json":
        guard let data = try? snapshot.encoded() else { return CLIOutput(stdout: "", stderr: "erro ao gerar JSON\n", exitCode: 1) }
        return CLIOutput(stdout: String(decoding: data, as: UTF8.self) + "\n", stderr: "", exitCode: 0)
    case "recomendada":
        guard let pick = snapshot.recommended else {
            return CLIOutput(stdout: "", stderr: "nenhuma conta com folga agora\n", exitCode: 1)
        }
        return CLIOutput(stdout: pick + "\n", stderr: "", exitCode: 0)
    default:
        return CLIOutput(stdout: summary.text + "\n", stderr: "", exitCode: 0)
    }
}
