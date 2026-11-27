import Foundation

/// Campo de CSV: entre aspas (com aspas duplicadas) quando tem vírgula, aspas ou quebra de linha.
private func csvField(_ value: String) -> String {
    guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return value }
    return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

/// Horas do relatório em CSV, uma linha por sessão: projeto, conta, sessão, título, início e horas (ponto decimal).
public func csvReport(_ report: HoursReport, titles: [String: String], calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    var lines = ["projeto,conta,sessao,titulo,inicio,horas"]
    for project in report.projects {
        for session in project.sessions {
            lines.append([project.project, session.account, session.sessionId, titles[session.sessionId] ?? "",
                          formatter.string(from: session.start), String(format: "%.2f", session.seconds / 3600)]
                .map(csvField).joined(separator: ","))
        }
    }
    return lines.joined(separator: "\n") + "\n"
}
