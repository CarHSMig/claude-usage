import Foundation

public enum AccountState: Equatable, Sendable {
    case loading
    case ok(Usage, stale: Bool)
    case loginExpired
    /// Falhou sem ter números anteriores para mostrar (sem rede, erro do servidor ou resposta inesperada).
    case unavailable
}

/// Resultado da consulta de identidade feita junto com a busca de uso (só quando o token mudou).
private struct IdentityLookup: Sendable {
    let token: String
    let identity: AccountIdentity?
}

private enum FetchOutcome: Sendable {
    case usage(Usage, IdentityLookup?)
    case loginExpired
    case rateLimited(retryAfter: TimeInterval?)
    case failed
}

@MainActor
public final class UsageStore: ObservableObject {
    @Published public private(set) var states: [String: AccountState]
    /// Contas com uma busca em andamento, para a interface mostrar que o clique foi recebido.
    @Published public private(set) var refreshing: Set<String> = []
    /// Contas em pausa por excesso de consultas (HTTP 429), com a hora em que voltam a ser consultadas.
    @Published public private(set) var rateLimitedUntil: [String: Date] = [:]
    /// Quem está logado em cada conta, quando o servidor informa.
    @Published public private(set) var identities: [String: AccountIdentity] = [:]

    public let accounts: [Account]
    private let source: UsageSource
    private var lastRefresh: Date?
    private var lastAccountRefresh: [String: Date] = [:]
    private(set) var timer: Timer?
    private var inFlight: Task<Void, Never>?
    private var rateLimitFailures: [String: Int] = [:]
    private var identityTokens: [String: String] = [:]
    private var identityRetryAt: [String: Date] = [:]
    private var samples: [String: [UsageSample]] = [:]
    private var sampleWindow: [String: Date] = [:]

    /// Intervalo da atualização automática (Ajustes › Atualizar a cada). Mudar com o timer rodando reinicia o timer.
    public var refreshInterval: TimeInterval = 150 {
        didSet { if timer != nil, refreshInterval != oldValue { scheduleTimer() } }
    }
    /// Chamado a cada ciclo completo de atualização (início, timer e "Atualizar agora"), para sincronizar fontes secundárias.
    public var onFullRefresh: (@MainActor (Date) -> Void)?
    private static let clickDebounce: TimeInterval = 10
    private static let accountClickDebounce: TimeInterval = 5
    private static let backoffBase: TimeInterval = 300
    private static let backoffMax: TimeInterval = 1800
    private static let identityRetry: TimeInterval = 600
    private static let maxSamples = 120

    /// Pausa depois de um 429: dobra a cada falha seguida (5, 10, 20 e 30 min), respeitando o `Retry-After` do servidor.
    static func backoffDelay(failures: Int, retryAfter: TimeInterval?) -> TimeInterval {
        let growth = min(backoffBase * pow(2, Double(max(failures, 1) - 1)), backoffMax)
        return min(max(retryAfter ?? 0, growth), 3600)
    }

    public init(accounts: [Account], source: UsageSource) {
        self.accounts = accounts
        self.source = source
        self.states = Dictionary(uniqueKeysWithValues: accounts.map { ($0.label, .loading) })
    }

    public var recommendedLabel: String? {
        // Números desatualizados só contam se nenhuma conta tiver números atuais.
        var fresh: [String: Usage] = [:]
        var stale: [String: Usage] = [:]
        for (label, state) in states {
            if case .ok(let usage, let isStale) = state {
                if isStale { stale[label] = usage } else { fresh[label] = usage }
            }
        }
        return recommended(fresh.isEmpty ? stale : fresh, exhausting: exhaustingLabels())
    }

    /// Contas cuja sessão deve esgotar antes de renovar, no ritmo da última hora.
    public func exhaustingLabels(now: Date = Date()) -> Set<String> {
        Set(accounts.map(\.label).filter { sessionExhaustion(for: $0, now: now) != nil })
    }

    /// Se já houver uma atualização em andamento, espera por ela em vez de começar outra,
    /// para um resultado antigo nunca sobrescrever um mais novo.
    public func refresh(now: Date = Date()) async {
        onFullRefresh?(now)
        await run(accounts, now: now)
    }

    private func run(_ targets: [Account], now: Date) async {
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await performRefresh(targets, now: now) }
        inFlight = task
        await task.value
        inFlight = nil
    }

    private func performRefresh(_ requested: [Account], now: Date) async {
        if requested.count == accounts.count { lastRefresh = now }
        // Conta em pausa por 429 não é consultada: insistir só prolonga o bloqueio.
        let targets = requested.filter { (rateLimitedUntil[$0.label] ?? .distantPast) <= now }
        for account in targets { lastAccountRefresh[account.label] = now }
        refreshing.formUnion(targets.map(\.label))
        defer { refreshing.subtract(targets.map(\.label)) }
        let source = self.source
        let knownTokens = identityTokens
        let retryAt = identityRetryAt
        let outcomes = await withTaskGroup(of: (String, FetchOutcome).self) { group in
            for account in targets {
                group.addTask {
                    // O token é relido a cada ciclo para pegar renovações feitas pelo Claude Code.
                    guard let credential = await source.credential(for: account),
                          credential.expiresAt > Date() else {
                        return (account.label, .loginExpired)
                    }
                    do {
                        let usage = try await source.fetch(token: credential.accessToken)
                        // A identidade só é consultada quando o token muda, para não pesar nas consultas.
                        var lookup: IdentityLookup?
                        if knownTokens[account.label] != credential.accessToken,
                           (retryAt[account.label] ?? .distantPast) <= now {
                            lookup = IdentityLookup(token: credential.accessToken,
                                                    identity: await source.identity(token: credential.accessToken))
                        }
                        return (account.label, .usage(usage, lookup))
                    } catch UsageClientError.unauthorized {
                        return (account.label, .loginExpired)
                    } catch UsageClientError.rateLimited(let retryAfter) {
                        return (account.label, .rateLimited(retryAfter: retryAfter))
                    } catch {
                        return (account.label, .failed)
                    }
                }
            }
            var result: [String: FetchOutcome] = [:]
            for await (label, outcome) in group { result[label] = outcome }
            return result
        }
        for (label, outcome) in outcomes {
            switch outcome {
            case .usage(let usage, let lookup):
                states[label] = .ok(usage, stale: false)
                rateLimitedUntil[label] = nil
                rateLimitFailures[label] = nil
                record(usage.session, for: label, at: now)
                if let lookup { apply(lookup, to: label, at: now) }
            case .loginExpired:
                states[label] = .loginExpired
            case .rateLimited(let retryAfter):
                let failures = (rateLimitFailures[label] ?? 0) + 1
                rateLimitFailures[label] = failures
                rateLimitedUntil[label] = now.addingTimeInterval(Self.backoffDelay(failures: failures, retryAfter: retryAfter))
                keepLastNumbers(for: label)
            case .failed:
                keepLastNumbers(for: label)
            }
        }
    }

    /// Falha ao buscar: mantém os últimos números, marcados como desatualizados.
    private func keepLastNumbers(for label: String) {
        if case .ok(let usage, _) = states[label] {
            states[label] = .ok(usage, stale: true)
        } else {
            states[label] = .unavailable
        }
    }

    private func apply(_ lookup: IdentityLookup, to label: String, at now: Date) {
        if let identity = lookup.identity {
            identities[label] = identity
            identityTokens[label] = lookup.token
            identityRetryAt[label] = nil
        } else {
            identityRetryAt[label] = now.addingTimeInterval(Self.identityRetry)
        }
    }

    /// Guarda a leitura da sessão para projetar o ritmo; uma nova janela (renovou) recomeça o histórico.
    private func record(_ window: LimitWindow, for label: String, at now: Date) {
        let renewed = samples[label]?.last.map { window.utilization < $0.utilization - 0.5 } ?? false
        var moved = false
        if let previous = sampleWindow[label], let current = window.resetsAt {
            moved = abs(previous.timeIntervalSince(current)) > 300
        }
        if renewed || moved { samples[label] = [] }
        sampleWindow[label] = window.resetsAt
        var list = samples[label] ?? []
        list.append(UsageSample(date: now, utilization: window.utilization))
        samples[label] = Array(list.suffix(Self.maxSamples))
    }

    /// Leituras da sessão na janela atual, em ordem cronológica (a lista zera quando a sessão renova).
    public func sessionSamples(for label: String) -> [UsageSample] { samples[label] ?? [] }

    /// Quando a sessão da conta acaba se o ritmo da última hora continuar; `nil` se dura até renovar ou faltam dados.
    public func sessionExhaustion(for label: String, now: Date = Date()) -> Date? {
        guard case .ok(let usage, false)? = states[label] else { return nil }
        return projectedExhaustion(samples: samples[label] ?? [], resetsAt: usage.session.resetsAt, now: now)
    }

    /// Rótulos das outras pastas logadas na mesma conta do Claude que `label`.
    public func sharedLogin(for label: String) -> [String] {
        sharedLogins(identities)[label] ?? []
    }

    /// Colunas da janela: pastas no mesmo login do Claude viram uma coluna só, já que o uso é o mesmo.
    public var columns: [[Account]] { loginGroups(accounts, identities: identities) }

    /// A pasta cujos números representam a coluna: a de números atuais, senão a de números antigos, senão a primeira.
    public func representative(of group: [Account]) -> String {
        func isOk(_ label: String, stale: Bool) -> Bool {
            if case .ok(_, let isStale)? = states[label] { return isStale == stale }
            return false
        }
        let labels = group.map(\.label)
        return labels.first { isOk($0, stale: false) } ?? labels.first { isOk($0, stale: true) } ?? labels.first ?? ""
    }

    /// Nome da coluna em que a pasta aparece ("claude + proteo" quando dividem o login).
    public func columnName(containing label: String) -> String {
        let group = columns.first { $0.contains { $0.label == label } }
        return group.map { $0.map(\.label).joined(separator: " + ") } ?? label
    }

    /// Números atuais por coluna, para os avisos de limite: pastas no mesmo login contam uma vez só,
    /// e o aviso não sugere trocar para uma "outra" conta que é a mesma.
    public var freshUsageByColumn: [String: Usage] {
        var result: [String: Usage] = [:]
        for group in columns {
            let main = representative(of: group)
            if case .ok(let usage, false)? = states[main] {
                result[group.map(\.label).joined(separator: " + ")] = usage
            }
        }
        return result
    }

    /// Previsão de esgotar por coluna (mesmas chaves de `freshUsageByColumn`).
    public func exhaustionByColumn(now: Date = Date()) -> [String: Date] {
        var result: [String: Date] = [:]
        for group in columns {
            if let date = sessionExhaustion(for: representative(of: group), now: now) {
                result[group.map(\.label).joined(separator: " + ")] = date
            }
        }
        return result
    }

    /// Atualização disparada por clique; ignorada se houve outra há menos de 10 s.
    public func refreshIfIdle(now: Date = Date()) async {
        if let lastRefresh, now.timeIntervalSince(lastRefresh) < Self.clickDebounce { return }
        await refresh(now: now)
        lastRefresh = now
    }

    /// Atualização de uma conta só, disparada por clique no quadro dela; ignorada se essa conta
    /// foi atualizada há menos de 5 s (por clique ou pelo ciclo automático).
    public func refreshIfIdle(account label: String, now: Date = Date()) async {
        await refreshIfIdle(accounts: [label], now: now)
    }

    /// O mesmo para as pastas de uma coluna, numa busca só.
    public func refreshIfIdle(accounts labels: [String], now: Date = Date()) async {
        let targets = accounts.filter { account in
            guard labels.contains(account.label) else { return false }
            guard let last = lastAccountRefresh[account.label] else { return true }
            return now.timeIntervalSince(last) >= Self.accountClickDebounce
        }
        guard !targets.isEmpty else { return }
        await run(targets, now: now)
    }

    public func start() {
        Task { await refresh() }
        scheduleTimer()
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        // Modo comum: continua disparando com o menu aberto ou durante o arraste da janela.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
