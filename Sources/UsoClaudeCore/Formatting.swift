import Foundation

/// Tempo até a sessão renovar: "em 2h40", "em 35min" ou "—".
public func sessionResetText(_ resetsAt: Date?, now: Date) -> String {
    guard let resetsAt else { return "—" }
    let minutes = max(0, Int((resetsAt.timeIntervalSince(now) / 60).rounded()))
    if minutes < 60 { return "em \(minutes)min" }
    return String(format: "em %dh%02d", minutes / 60, minutes % 60)
}

/// Dia e hora em que o limite semanal renova: "dom 22:00" ou "—".
public func weeklyResetText(_ resetsAt: Date?, calendar: Calendar = .current) -> String {
    guard let resetsAt else { return "—" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "pt_BR")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "EEE HH:mm"
    return formatter.string(from: resetsAt).replacingOccurrences(of: ".", with: "").lowercased()
}

/// Hora do dia no formato "16:20".
public func clockText(_ date: Date, calendar: Calendar = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "pt_BR")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

/// O que o item da barra de menus mostra ao lado do ícone.
public enum MenuBarDisplay: String, CaseIterable, Sendable {
    case icon, session, sessionAndWeek
}

/// Texto do item da barra de menus para a conta indicada: % livre da sessão ("62%") ou sessão · semana livres
/// ("62 · 59"); "–" sem leitura; `nil` quando só o ícone deve aparecer.
public func menuBarText(_ usage: Usage?, display: MenuBarDisplay) -> String? {
    guard display != .icon else { return nil }
    guard let usage else { return "–" }
    let session = 100 - displayPercent(usage.session.utilization)
    let weekly = 100 - displayPercent(usage.weekly.utilization)
    return display == .session ? "\(session)%" : "\(session) · \(weekly)"
}
