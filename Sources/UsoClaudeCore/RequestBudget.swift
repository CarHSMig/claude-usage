import Foundation

/// Quem está pedindo: ações automáticas e do usuário podem usar todo o limite; atualizações da tela guardam reserva.
public enum RequestPriority: Sendable {
    case automatic, user, refresh
}

/// Limite de pedidos à API do Clockify (plano FREE: 30 por hora), em janela deslizante.
public struct RequestBudget: Codable, Sendable, Equatable {
    public var limit = 30
    public var window: TimeInterval = 3600
    /// Atualizações só acontecem se sobrarem ao menos estes pedidos.
    public var refreshReserve = 6
    public private(set) var stamps: [Date] = []
    public private(set) var blockedUntil: Date?

    public init() {}

    public func used(now: Date) -> Int { stamps.filter { now.timeIntervalSince($0) < window }.count }

    public func allows(_ priority: RequestPriority, now: Date) -> Bool {
        if let blockedUntil, blockedUntil > now { return false }
        let used = used(now: now)
        return priority == .refresh ? limit - used >= refreshReserve : used < limit
    }

    public mutating func record(now: Date) {
        stamps = stamps.filter { now.timeIntervalSince($0) < window } + [now]
    }

    /// O Clockify respondeu 429: nada até o pedido mais antigo da janela sair dela.
    public mutating func rateLimited(now: Date) {
        let live = stamps.filter { now.timeIntervalSince($0) < window }
        blockedUntil = (live.min() ?? now).addingTimeInterval(window)
    }

    /// Quando um pedido automático volta a ser possível (nil se já é).
    public func freeAt(now: Date) -> Date? {
        if allows(.automatic, now: now) { return nil }
        if let blockedUntil, blockedUntil > now { return blockedUntil }
        let live = stamps.filter { now.timeIntervalSince($0) < window }.sorted()
        let excess = live.count - limit
        return excess >= 0 ? live[excess].addingTimeInterval(window) : nil
    }
}
