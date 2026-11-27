import Foundation

/// Quem está logado numa pasta de configuração do Claude Code.
public struct AccountIdentity: Sendable, Equatable {
    public let uuid: String
    public let email: String
    /// "Max", "Pro" ou `nil` se o plano não é nenhum dos dois.
    public let plan: String?

    public init(uuid: String, email: String, plan: String?) {
        self.uuid = uuid
        self.email = email
        self.plan = plan
    }

    /// "email · Max", para o quadro da conta e o tooltip.
    public var summary: String { plan.map { "\(email) · \($0)" } ?? email }
}

private struct RawProfile: Decodable {
    struct Account: Decodable {
        let uuid: String
        let email: String
        let has_claude_max: Bool?
        let has_claude_pro: Bool?
    }
    let account: Account
}

/// Lê a resposta de `/api/oauth/profile`, ignorando os campos que não usamos.
public func parseIdentity(_ data: Data) -> AccountIdentity? {
    guard let raw = try? JSONDecoder().decode(RawProfile.self, from: data) else { return nil }
    let plan = raw.account.has_claude_max == true ? "Max" : (raw.account.has_claude_pro == true ? "Pro" : nil)
    return AccountIdentity(uuid: raw.account.uuid, email: raw.account.email, plan: plan)
}

/// Agrupa as pastas logadas na mesma conta do Claude (mesmo `uuid`), na ordem do `accounts.json`.
/// Pastas sem identidade conhecida ficam cada uma no seu grupo.
public func loginGroups(_ accounts: [Account], identities: [String: AccountIdentity]) -> [[Account]] {
    var groups: [[Account]] = []
    var groupOf: [String: Int] = [:]
    for account in accounts {
        if let uuid = identities[account.label]?.uuid {
            if let index = groupOf[uuid] {
                groups[index].append(account)
                continue
            }
            groupOf[uuid] = groups.count
        }
        groups.append([account])
    }
    return groups
}

/// Para cada conta, os rótulos das outras pastas logadas na mesma conta do Claude (mesmo `uuid`).
/// Contas que não dividem login com ninguém ficam de fora.
public func sharedLogins(_ identities: [String: AccountIdentity]) -> [String: [String]] {
    var result: [String: [String]] = [:]
    for (label, identity) in identities {
        let others = identities.filter { $0.key != label && $0.value.uuid == identity.uuid }.keys.sorted()
        if !others.isEmpty { result[label] = others }
    }
    return result
}
