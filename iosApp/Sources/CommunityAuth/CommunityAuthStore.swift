import Foundation
import Security

protocol CommunityAuthSessionStorage: Sendable {
    func load() -> CommunitySavedSession?
    func save(_ session: CommunitySavedSession)
    func clear()
}

/// Isolated Keychain storage for shared community campus-email sessions.
/// Never touched by school CAS AccountCleanupCoordinator.
final class KeychainCommunityAuthStore: CommunityAuthSessionStorage, Sendable {
    static let service = "com.upcpocket.ios.community-auth"
    static let account = "session-v1"

    private let service: String
    private let account: String

    init(service: String = KeychainCommunityAuthStore.service, account: String = KeychainCommunityAuthStore.account) {
        self.service = service
        self.account = account
    }

    func load() -> CommunitySavedSession? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        guard let decoded = try? JSONDecoder().decode(CommunitySavedSession.self, from: data),
              !decoded.token.isEmpty
        else {
            clear()
            return nil
        }
        return decoded
    }

    func save(_ session: CommunitySavedSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery.merge(attributes) { _, new in new }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    func clear() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

final class InMemoryCommunityAuthStore: CommunityAuthSessionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var session: CommunitySavedSession?

    init(initial: CommunitySavedSession? = nil) {
        session = initial
    }

    func load() -> CommunitySavedSession? {
        lock.withLock { session }
    }

    func save(_ session: CommunitySavedSession) {
        lock.withLock { self.session = session }
    }

    func clear() {
        lock.withLock { session = nil }
    }
}
