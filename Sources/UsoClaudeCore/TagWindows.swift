import Foundation

/// Faixa de horário de um projeto que dá uma etiqueta às entradas (ex.: 08:00–18:00 → "Comercial").
/// `endMinute <= startMinute` cruza a meia-noite; o dia da semana vale para o dia em que a faixa começa.
public struct TagWindow: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var startMinute: Int
    public var endMinute: Int
    /// Padrão do `Calendar`: 1 = domingo … 7 = sábado.
    public var weekdays: Set<Int>
    public var tagId: String

    public init(id: UUID = UUID(), startMinute: Int, endMinute: Int, weekdays: Set<Int> = [2, 3, 4, 5, 6], tagId: String) {
        self.id = id
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
        self.tagId = tagId
    }

    var lengthMinutes: Int { endMinute > startMinute ? endMinute - startMinute : 1440 - startMinute + endMinute }

    /// Ocorrência da faixa que começa no dia `day` (início do dia), se o dia da semana estiver marcado.
    func occurrence(onDayStarting day: Date, calendar: Calendar) -> DateInterval? {
        guard weekdays.contains(calendar.component(.weekday, from: day)),
              let start = calendar.date(byAdding: .minute, value: startMinute, to: day),
              let end = calendar.date(byAdding: .minute, value: startMinute + lengthMinutes, to: day) else { return nil }
        return DateInterval(start: start, end: end)
    }
}

/// Duas faixas marcam algum mesmo minuto da semana.
public func windowsOverlap(_ windows: [TagWindow]) -> Bool {
    var seen = Set<Int>()
    for window in windows {
        var slots = Set<Int>()
        for weekday in window.weekdays {
            let base = (weekday - 1) * 1440 + window.startMinute
            for minute in stride(from: 0, to: window.lengthMinutes, by: 1) { slots.insert((base + minute) % 10080) }
        }
        if !seen.isDisjoint(with: slots) { return true }
        seen.formUnion(slots)
    }
    return false
}

/// Etiqueta da faixa que contém o instante (ou nil fora de qualquer faixa).
public func windowTag(at date: Date, windows: [TagWindow], calendar: Calendar) -> String? {
    let today = calendar.startOfDay(for: date)
    guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
    for window in windows {
        for day in [yesterday, today] {
            if let o = window.occurrence(onDayStarting: day, calendar: calendar), o.start <= date, date < o.end {
                return window.tagId
            }
        }
    }
    return nil
}

public struct EntrySegment: Equatable, Sendable {
    public let start: Date
    public let end: Date
    public let tagId: String?

    public init(start: Date, end: Date, tagId: String?) {
        self.start = start
        self.end = end
        self.tagId = tagId
    }
}

/// Corta a entrada nos limites das faixas; trechos vizinhos com a mesma etiqueta ficam juntos.
public func splitByWindows(start: Date, end: Date, windows: [TagWindow], calendar: Calendar) -> [EntrySegment] {
    guard end > start else { return [] }
    var cuts = Set<Date>()
    var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: start)) ?? start
    while day <= end {
        for window in windows {
            if let o = window.occurrence(onDayStarting: day, calendar: calendar) {
                for edge in [o.start, o.end] where edge > start && edge < end { cuts.insert(edge) }
            }
        }
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
        day = next
    }
    let points = [start] + cuts.sorted() + [end]
    var segments: [EntrySegment] = []
    for (a, b) in zip(points, points.dropFirst()) {
        let tag = windowTag(at: a, windows: windows, calendar: calendar)
        if let last = segments.last, last.tagId == tag {
            segments[segments.count - 1] = EntrySegment(start: last.start, end: b, tagId: tag)
        } else {
            segments.append(EntrySegment(start: a, end: b, tagId: tag))
        }
    }
    return segments
}

/// Etiquetas de um trecho: tira as que vêm de faixas do projeto, mantém as manuais e acrescenta a do trecho.
public func segmentTags(_ entryTags: [String], segmentTag: String?, windows: [TagWindow]) -> [String] {
    let windowTags = Set(windows.map(\.tagId))
    var result = entryTags.filter { !windowTags.contains($0) }
    var seen = Set<String>()
    result = result.filter { seen.insert($0).inserted }
    if let segmentTag, !result.contains(segmentTag) { result.append(segmentTag) }
    return result
}
