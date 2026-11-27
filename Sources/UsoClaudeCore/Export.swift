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

/// Resumo do dia em Markdown (para daily/standup): horas por projeto, itens concluídos e pendentes.
/// Seções sem conteúdo ficam de fora; observações e cabeçalhos das notas não entram.
public func dailySummary(day: Date, report: HoursReport, notes: [NoteLine], calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "pt_BR")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "EEE, dd/MM"
    func short(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "\(minutes)min" : String(format: "%dh%02d", minutes / 60, minutes % 60)
    }
    var lines = ["## Resumo de \(formatter.string(from: day).replacingOccurrences(of: ".", with: "").lowercased())"]
    if report.total > 0 {
        lines.append("")
        lines.append("**Horas de IA:** \(formatHours(report.total))")
        lines += report.projects.map { "- \($0.project): \(short($0.total))" }
    }
    let items = notes.filter { noteLineKind($0.text) == .item && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    for (title, done) in [("Concluído", true), ("Pendente", false)] {
        let group = items.filter { $0.done == done }
        guard !group.isEmpty else { continue }
        lines.append("")
        lines.append("**\(title):**")
        lines += group.map { "- \($0.text.trimmingCharacters(in: .whitespaces))" }
    }
    return lines.joined(separator: "\n")
}
