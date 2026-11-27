import Foundation

/// Uma leitura do uso da sessão num instante.
public struct UsageSample: Sendable, Equatable {
    public let date: Date
    public let utilization: Double

    public init(date: Date, utilization: Double) {
        self.date = date
        self.utilization = utilization
    }
}

/// Quando o limite acaba se o ritmo da última hora continuar, ou `nil` se ele dura até renovar.
/// Só projeta com pelo menos 10 min de leituras, para não extrapolar um pico curto; sem consumo no período não há previsão.
public func projectedExhaustion(samples: [UsageSample], resetsAt: Date?, now: Date) -> Date? {
    let window: TimeInterval = 3600
    let minimumSpan: TimeInterval = 600
    let recent = samples.filter { now.timeIntervalSince($0.date) <= window }.sorted { $0.date < $1.date }
    guard let first = recent.first, let last = recent.last,
          last.date.timeIntervalSince(first.date) >= minimumSpan else { return nil }
    let gained = last.utilization - first.utilization
    let remaining = 100 - last.utilization
    guard gained > 0, remaining > 0 else { return nil }
    let rate = gained / last.date.timeIntervalSince(first.date)
    let exhaustion = max(last.date.addingTimeInterval(remaining / rate), now)
    if let resetsAt, exhaustion >= resetsAt { return nil }
    return exhaustion
}
