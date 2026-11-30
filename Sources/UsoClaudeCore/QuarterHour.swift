import Foundation

/// Grade de 15 minutos das entradas do Clockify (no fuso do calendário).
private let quarter: TimeInterval = 15 * 60

/// Arredonda para baixo até a marca de 15 min (:00, :15, :30, :45).
public func floorQuarter(_ date: Date, calendar: Calendar) -> Date {
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    var floored = c
    floored.minute = ((c.minute ?? 0) / 15) * 15
    floored.second = 0
    return calendar.date(from: floored) ?? date
}

/// Arredonda para cima até a marca de 15 min; data já na grade fica igual.
public func ceilQuarter(_ date: Date, calendar: Calendar) -> Date {
    let floor = floorQuarter(date, calendar: calendar)
    return floor == date ? date : floor.addingTimeInterval(quarter)
}

/// Encaixa uma entrada na grade sem sobrepor as vizinhas: início para baixo (mas não antes do fim da anterior),
/// fim para cima (mas não depois do início da seguinte), mínimo de 15 min. `nil` quando não sobra nada.
public func fitEntry(start: Date, end: Date, previousEnd: Date?, nextStart: Date?,
                     calendar: Calendar) -> (start: Date, end: Date)? {
    var s = floorQuarter(start, calendar: calendar)
    if let previousEnd, previousEnd > s { s = ceilQuarter(previousEnd, calendar: calendar) }
    var e = max(ceilQuarter(end, calendar: calendar), s.addingTimeInterval(quarter))
    if let nextStart, nextStart < e { e = floorQuarter(nextStart, calendar: calendar) }
    return e > s ? (s, e) : nil
}
