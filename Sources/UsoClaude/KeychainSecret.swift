import Foundation
import Security

/// Chaves de API no Keychain do usuário (nunca em arquivo).
///
/// A leitura fica em memória depois da primeira vez: o app é assinado ad-hoc, então a cada reinstalação o
/// Keychain volta a pedir permissão, e ler a cada redesenho da tela (ex.: `ClockifyStore.isConfigured`)
/// abriria um pedido atrás do outro. Com o cache é no máximo um pedido por chave a cada abertura do app.
struct KeychainSecret: Sendable {
    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        /// `nil` = ainda não lido; `.some(nil)` = lido e sem chave (ou acesso negado).
        private var values: [String: String?] = [:]

        func value(_ service: String, load: () -> String?) -> String? {
            lock.lock()
            defer { lock.unlock() }
            if let cached = values[service] { return cached }
            let loaded = load()
            values[service] = .some(loaded)
            return loaded
        }

        func set(_ service: String, _ value: String?) {
            lock.lock()
            values[service] = .some(value)
            lock.unlock()
        }
    }

    /// Chave da API do Clockify.
    static let clockify = KeychainSecret(service: "UsoClaude.clockify")
    /// Chave da API do Claude (Anthropic), usada para aprimorar as notas.
    static let anthropic = KeychainSecret(service: "UsoClaude.anthropic")

    let service: String
    private let account = "apiKey"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read() -> String? { Self.cache.value(service, load: readFromKeychain) }

    private func readFromKeychain() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String) throws {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(q as CFDictionary, nil)
            guard added == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(added)) }
        } else if status != errSecSuccess {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        Self.cache.set(service, key)
    }

    func delete() {
        SecItemDelete(query as CFDictionary)
        Self.cache.set(service, nil)
    }
}
