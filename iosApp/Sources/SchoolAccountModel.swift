import Foundation
import Observation
import Security
import UPCPocketKit

struct SchoolAccountCredential: Codable {
    let username: String
    let password: String
}

struct SchoolAccountRecord: Codable {
    let credential: SchoolAccountCredential
    let version: String
}

@MainActor protocol SchoolAccountVault {
    func read() throws -> SchoolAccountRecord?
    func write(_ record: SchoolAccountRecord) throws
    func delete() throws
}

enum SchoolAccountKeychainFailure: Equatable {
    case interactionNotAllowed, missingEntitlement, other

    init(status: OSStatus) {
        switch status {
        case errSecInteractionNotAllowed: self = .interactionNotAllowed
        case errSecMissingEntitlement: self = .missingEntitlement
        default: self = .other
        }
    }

    var message: String {
        switch self {
        case .interactionNotAllowed: "钥匙串暂时无法访问，请解锁设备后重试。"
        case .missingEntitlement: "当前应用没有访问钥匙串的权限，请联系应用提供方检查签名配置。"
        case .other: "钥匙串暂时不可用，请重试；如果问题持续，请联系应用提供方。"
        }
    }
}

enum SchoolAccountError: Error {
    case unavailable, corrupted, invalid, invalidAccount, invalidPassword, mismatch, busy, cleanup, accountChanged
    case keychain(SchoolAccountKeychainFailure)
}

@MainActor protocol SchoolAccountCleanupStore {
    func isCleanupPending() -> Bool
    func markCleanupPending() throws
    func clearCleanupPending() throws
}

@MainActor struct FileSchoolAccountCleanupStore: SchoolAccountCleanupStore {
    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketAccount", isDirectory: true)
            .appendingPathComponent("cleanup-pending.v1", isDirectory: false)
    }

    func isCleanupPending() -> Bool {
        guard let fileURL else { return false }
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    func markCleanupPending() throws {
        guard let fileURL else { throw SchoolAccountError.cleanup }
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            Self.excludeFromBackup(dir)
            try Data([1]).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Self.excludeFromBackup(fileURL)
        } catch {
            throw SchoolAccountError.cleanup
        }
    }

    func clearCleanupPending() throws {
        guard let fileURL else { return }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                throw SchoolAccountError.cleanup
            }
        }
    }

    private static func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }
}

@MainActor final class InMemoryAccountCleanupStore: SchoolAccountCleanupStore {
    var pending = false
    var failMark = false
    var failClear = false

    func isCleanupPending() -> Bool { pending }

    func markCleanupPending() throws {
        if failMark { throw SchoolAccountError.cleanup }
        pending = true
    }

    func clearCleanupPending() throws {
        if failClear { throw SchoolAccountError.cleanup }
        pending = false
    }
}

@MainActor struct KeychainSchoolAccountVault: SchoolAccountVault {
    private let service = "com.upcpocket.ios.school-account.v1"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "school-account",
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> SchoolAccountRecord? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SchoolAccountError.keychain(.init(status: status)) }
        guard let data = value as? Data else { throw SchoolAccountError.corrupted }
        guard let record = try? JSONDecoder().decode(SchoolAccountRecord.self, from: data),
              !record.version.isEmpty else { throw SchoolAccountError.corrupted }
        guard !record.credential.username.isEmpty, !record.credential.password.isEmpty else { throw SchoolAccountError.corrupted }
        return record
    }

    func write(_ record: SchoolAccountRecord) throws {
        let data = try JSONEncoder().encode(record)
        let update = [kSecValueData as String: data,
                      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String: Any]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes.merge(update) { _, new in new }
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw SchoolAccountError.keychain(.init(status: addStatus)) }
        } else if status != errSecSuccess { throw SchoolAccountError.keychain(.init(status: status)) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SchoolAccountError.keychain(.init(status: status)) }
    }
}

/// Contains no credentials; safe to query from a KMP worker thread.
final class SchoolAccountAuthorizationToken: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var valid = true
    private var timetableGate: TimetableAuthorization?
    private var readTasks: [UUID: () -> Void] = [:]

    @MainActor
    func authorizedRead<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let (id, task) = try registerRead(operation)
        defer { unregisterRead(id) }
        return try await withTaskCancellationHandler {
            let value = try await task.value
            try Task.checkCancellation()
            guard isValid() else { throw CancellationError() }
            return value
        } onCancel: { task.cancel() }
    }

    @MainActor
    private func registerRead<T>(_ operation: @escaping @MainActor () async throws -> T) throws -> (UUID, Task<T, Error>) {
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        guard valid else { throw CancellationError() }
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            try Task.checkCancellation()
            guard self?.isValid() == true else { throw CancellationError() }
            return try await operation()
        }
        readTasks[id] = { task.cancel() }
        return (id, task)
    }

    private func unregisterRead(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        readTasks.removeValue(forKey: id)
    }

    func timetableAuthorization() -> TimetableAuthorization? {
        lock.lock()
        defer { lock.unlock() }
        guard valid else { return nil }
        if let timetableGate { return timetableGate }
        let gate = TimetableAuthorization(withAuthorization: { [weak self] action in
            KotlinBoolean(bool: self?.performIfValid { _ = action() } ?? false)
        })
        timetableGate = gate
        return gate
    }

    func isValid() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return valid
    }

    func performIfValid(_ action: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard valid else { return false }
        action()
        return true
    }

    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        guard valid else { return }
        valid = false
        let pendingReads = Array(readTasks.values)
        readTasks.removeAll()
        pendingReads.forEach { $0() }
        // Keep revocation inside the boundary observed by other threads. The
        // recursive lock permits synchronous cancellation callbacks to re-enter.
        timetableGate?.revoke()
    }
}

@MainActor @Observable final class SchoolAccountModel {
    struct BalanceAccount: Equatable {
        let version: String
        let studentId: String
    }

    static let maxAccountLength = 128
    static let maxPasswordLength = 512

    static func normalizeAccountUsername(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= maxAccountLength,
              trimmed.utf16.count <= maxAccountLength else { return nil }
        guard !trimmed.unicodeScalars.contains(where: {
            $0.properties.isWhitespace || $0.properties.generalCategory == .control
        }) else { return nil }
        return trimmed
    }

    static func isValidPassword(_ password: String) -> Bool {
        !password.isEmpty
            && password.count <= maxPasswordLength
            && password.utf16.count <= maxPasswordLength
            && !password.unicodeScalars.contains(where: { $0.value == 0 })
    }

    enum Status { case loading, missing, saved, corrupted, unavailable }
    private enum Identity: Equatable { case unknown, missing, saved(String), untrusted }
    private(set) var status: Status = .loading
    private(set) var maskedUsername: String?
    private(set) var keychainFailure: SchoolAccountKeychainFailure = .other
    private(set) var isChanging = false
    private(set) var cleanupRequired = false
    // Subscribers can retain this during a process lifetime; repeated reads of the
    // same item do not invalidate account-bound results.
    private(set) var revision = 0
    @ObservationIgnored private var identity: Identity = .unknown
    @ObservationIgnored private var authorization = SchoolAccountAuthorizationToken()
    @ObservationIgnored var onAccountCleanup: (@MainActor () async throws -> Void)?
    private let vault: any SchoolAccountVault
    private let cleanupStore: any SchoolAccountCleanupStore

    init(
        vault: (any SchoolAccountVault)? = nil,
        cleanupStore: (any SchoolAccountCleanupStore)? = nil
    ) {
        self.vault = vault ?? KeychainSchoolAccountVault()
        let resolvedCleanupStore = cleanupStore ?? (vault == nil ? FileSchoolAccountCleanupStore() : InMemoryAccountCleanupStore())
        self.cleanupStore = resolvedCleanupStore
        self.cleanupRequired = resolvedCleanupStore.isCleanupPending()
    }

    var hasSavedAccount: Bool {
        guard !cleanupRequired else { return false }
        if case .saved = status { return true }
        return false
    }

    func authorizationToken() -> SchoolAccountAuthorizationToken? {
        (isChanging || cleanupRequired) ? nil : authorization
    }

    private func invalidateAuthorization() {
        authorization.invalidate()
        authorization = SchoolAccountAuthorizationToken()
    }

    private func setIdentity(_ next: Identity) {
        if identity != next {
            invalidateAuthorization()
            identity = next
            revision += 1
        }
    }

    private func accept(_ record: SchoolAccountRecord?) {
        keychainFailure = .other
        guard let record else {
            status = .missing; maskedUsername = nil; setIdentity(.missing); return
        }
        status = .saved
        let name = record.credential.username
        maskedUsername = name.count > 2 ? "\(name.prefix(1))***\(name.suffix(1))" : "***"
        setIdentity(.saved(record.version))
    }

    private func reject(_ error: Error) {
        if case SchoolAccountError.corrupted = error { status = .corrupted }
        else {
            status = .unavailable
            if case SchoolAccountError.keychain(let failure) = error { keychainFailure = failure }
            else { keychainFailure = .other }
        }
        maskedUsername = nil
        setIdentity(.untrusted)
    }

    func restore() {
        guard !isChanging else { return }
        if cleanupStore.isCleanupPending() {
            cleanupRequired = true
            invalidateAuthorization()
        }
        do { accept(try vault.read()) } catch { reject(error) }
    }

    func credentialForLogin() throws -> SchoolAccountCredential? {
        guard !cleanupRequired else { throw SchoolAccountError.cleanup }
        guard !isChanging else { throw SchoolAccountError.busy }
        guard status != .unavailable, status != .corrupted, status != .loading else { throw SchoolAccountError.unavailable }
        do {
            let previous = identity
            let record = try vault.read()
            accept(record)
            guard !cleanupRequired else { throw SchoolAccountError.cleanup }
            guard let record else { return nil }
            guard previous == identity else { throw SchoolAccountError.busy }
            return record.credential
        } catch SchoolAccountError.busy { throw SchoolAccountError.busy }
        catch SchoolAccountError.cleanup { throw SchoolAccountError.cleanup }
        catch { reject(error); throw error }
    }

    func balanceAccount() throws -> BalanceAccount? {
        guard !cleanupRequired else { throw SchoolAccountError.cleanup }
        guard !isChanging else { throw SchoolAccountError.busy }
        guard status != .unavailable, status != .corrupted, status != .loading else { throw SchoolAccountError.unavailable }
        do {
            let previous = identity
            let record = try vault.read()
            accept(record)
            guard !cleanupRequired else { throw SchoolAccountError.cleanup }
            guard let record else { return nil }
            guard previous == identity else { throw SchoolAccountError.busy }
            return BalanceAccount(version: record.version, studentId: record.credential.username)
        } catch SchoolAccountError.busy { throw SchoolAccountError.busy }
        catch SchoolAccountError.cleanup { throw SchoolAccountError.cleanup }
        catch { reject(error); throw error }
    }

    func save(username: String, password: String, confirmation: String, timetable: TimetableModel, expectedRevision: Int? = nil) async throws {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else { throw SchoolAccountError.invalid }
        guard Self.isValidPassword(password) else { throw SchoolAccountError.invalidPassword }
        guard password == confirmation else { throw SchoolAccountError.mismatch }
        let normalizedName: String?
        if trimmed.isEmpty {
            normalizedName = nil
        } else {
            guard let validName = Self.normalizeAccountUsername(username) else {
                throw SchoolAccountError.invalidAccount
            }
            normalizedName = validName
        }
        let previousIdentity = identity
        var originalUsername: String?
        try await change(timetable: timetable, clearingCorruption: false, expectedRevision: expectedRevision, verifyIdentity: normalizedName == nil, prepare: { current in
            guard normalizedName == nil else { return }
            guard let current else { throw SchoolAccountError.invalid }
            guard previousIdentity == .saved(current.version) else { throw SchoolAccountError.accountChanged }
            originalUsername = current.credential.username
        }) {
            let name = originalUsername ?? normalizedName!
            let record = SchoolAccountRecord(credential: SchoolAccountCredential(username: name, password: password), version: UUID().uuidString)
            try self.vault.write(record)
            self.accept(record)
        }
    }

    func recoverPendingCleanup(timetable: TimetableModel) async -> Bool {
        if !cleanupRequired && !cleanupStore.isCleanupPending() {
            return true
        }
        guard !isChanging else { return false }
        cleanupRequired = true
        invalidateAuthorization()
        isChanging = true
        defer { isChanging = false }
        do {
            try await onAccountCleanup?()
            try await timetable.clearSessionAndCache {}
            try cleanupStore.clearCleanupPending()
            cleanupRequired = false
            do { accept(try vault.read()) } catch { reject(error) }
            return true
        } catch {
            cleanupRequired = true
            return false
        }
    }

    func delete(timetable: TimetableModel, expectedRevision: Int? = nil) async throws {
        try await change(timetable: timetable, clearingCorruption: false, expectedRevision: expectedRevision) {
            try self.vault.delete()
            self.accept(nil)
        }
    }

    func clearCorrupted(timetable: TimetableModel) async throws {
        try await change(timetable: timetable, clearingCorruption: true) {
            do { _ = try self.vault.read(); throw SchoolAccountError.invalid }
            catch SchoolAccountError.corrupted { }
            try self.vault.delete()
            self.accept(nil)
        }
    }

    private func change(timetable: TimetableModel, clearingCorruption: Bool, expectedRevision: Int? = nil, verifyIdentity: Bool = false, prepare: (SchoolAccountRecord?) throws -> Void = { _ in }, commit: () throws -> Void) async throws {
        guard !isChanging else { throw SchoolAccountError.busy }
        if let expectedRevision, expectedRevision != revision { throw SchoolAccountError.accountChanged }
        var checkedVersion: String?
        var checkedUsername: String?
        guard status != .loading, status != .unavailable else { throw SchoolAccountError.unavailable }
        if clearingCorruption {
            guard status == .corrupted else { throw SchoolAccountError.invalid }
            do {
                let record = try vault.read()
                accept(record)
                throw SchoolAccountError.invalid
            } catch SchoolAccountError.corrupted {
                // An item was read but could not be decoded; deletion is user-confirmed.
            } catch SchoolAccountError.invalid { throw SchoolAccountError.invalid }
            catch { reject(error); throw SchoolAccountError.unavailable }
        } else {
            guard status != .corrupted else { throw SchoolAccountError.corrupted }
            let current: SchoolAccountRecord?
            do { current = try vault.read(); accept(current) }
            catch { reject(error); throw error }
            if let expectedRevision, expectedRevision != revision { throw SchoolAccountError.accountChanged }
            try prepare(current)
            if verifyIdentity || expectedRevision != nil {
                checkedVersion = current?.version
                checkedUsername = current?.credential.username
            }
        }
        invalidateAuthorization()
        isChanging = true
        defer { isChanging = false }
        do {
            do {
                try cleanupStore.markCleanupPending()
            } catch {
                throw SchoolAccountError.cleanup
            }
            cleanupRequired = true
            do {
                try await onAccountCleanup?()
            } catch {
                throw SchoolAccountError.cleanup
            }
            try await timetable.clearSessionAndCache {
                do {
                    try self.cleanupStore.clearCleanupPending()
                } catch {
                    throw SchoolAccountError.cleanup
                }
                self.cleanupRequired = false
                if verifyIdentity || expectedRevision != nil {
                    let current = try self.vault.read()
                    guard current?.version == checkedVersion, current?.credential.username == checkedUsername else {
                        self.accept(current)
                        throw SchoolAccountError.accountChanged
                    }
                }
                try commit()
            }
        }
        catch TimetableModel.AccountChangeError.busy { throw SchoolAccountError.busy }
        catch TimetableModel.AccountChangeError.cleanup { throw SchoolAccountError.cleanup }
        catch SchoolAccountError.busy { throw SchoolAccountError.busy }
        catch SchoolAccountError.cleanup { throw SchoolAccountError.cleanup }
        catch SchoolAccountError.accountChanged { throw SchoolAccountError.accountChanged }
        catch {
            let operationError = error
            do { accept(try vault.read()) } catch { reject(error) }
            if case SchoolAccountError.keychain = operationError { throw operationError }
            throw SchoolAccountError.unavailable
        }
    }
}
