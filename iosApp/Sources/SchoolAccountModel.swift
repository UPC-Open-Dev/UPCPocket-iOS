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
    case unavailable, corrupted, invalid, mismatch, busy, cleanup, accountChanged
    case keychain(SchoolAccountKeychainFailure)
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

    enum Status { case loading, missing, saved, corrupted, unavailable }
    private enum Identity: Equatable { case unknown, missing, saved(String), untrusted }
    private(set) var status: Status = .loading
    private(set) var maskedUsername: String?
    private(set) var keychainFailure: SchoolAccountKeychainFailure = .other
    private(set) var isChanging = false
    // Subscribers can retain this during a process lifetime; repeated reads of the
    // same item do not invalidate account-bound results.
    private(set) var revision = 0
    @ObservationIgnored private var identity: Identity = .unknown
    @ObservationIgnored private var authorization = SchoolAccountAuthorizationToken()
    @ObservationIgnored var onAccountCleanup: (@MainActor () async throws -> Void)?
    private let vault: any SchoolAccountVault

    init(vault: (any SchoolAccountVault)? = nil) { self.vault = vault ?? KeychainSchoolAccountVault() }
    var hasSavedAccount: Bool { if case .saved = status { return true }; return false }

    func authorizationToken() -> SchoolAccountAuthorizationToken? {
        isChanging ? nil : authorization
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
        do { accept(try vault.read()) } catch { reject(error) }
    }

    func credentialForLogin() throws -> SchoolAccountCredential? {
        guard !isChanging else { throw SchoolAccountError.busy }
        guard status != .unavailable, status != .corrupted, status != .loading else { throw SchoolAccountError.unavailable }
        do {
            let previous = identity
            let record = try vault.read()
            accept(record)
            guard let record else { return nil }
            guard previous == identity else { throw SchoolAccountError.busy }
            return record.credential
        } catch SchoolAccountError.busy { throw SchoolAccountError.busy }
        catch { reject(error); throw error }
    }

    func balanceAccount() throws -> BalanceAccount? {
        guard !isChanging else { throw SchoolAccountError.busy }
        guard status != .unavailable, status != .corrupted, status != .loading else { throw SchoolAccountError.unavailable }
        do {
            let previous = identity
            let record = try vault.read()
            accept(record)
            guard let record else { return nil }
            guard previous == identity else { throw SchoolAccountError.busy }
            return BalanceAccount(version: record.version, studentId: record.credential.username)
        } catch SchoolAccountError.busy { throw SchoolAccountError.busy }
        catch { reject(error); throw error }
    }

    func save(username: String, password: String, confirmation: String, timetable: TimetableModel, expectedRevision: Int? = nil) async throws {
        let clean = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else { throw SchoolAccountError.invalid }
        guard password == confirmation else { throw SchoolAccountError.mismatch }
        let previousIdentity = identity
        var originalUsername: String?
        try await change(timetable: timetable, clearingCorruption: false, expectedRevision: expectedRevision, verifyIdentity: clean.isEmpty, prepare: { current in
            guard clean.isEmpty else { return }
            guard let current else { throw SchoolAccountError.invalid }
            guard previousIdentity == .saved(current.version) else { throw SchoolAccountError.accountChanged }
            originalUsername = current.credential.username
        }) {
            let name = originalUsername ?? clean
            let record = SchoolAccountRecord(credential: SchoolAccountCredential(username: name, password: password), version: UUID().uuidString)
            try self.vault.write(record)
            self.accept(record)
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
            try await onAccountCleanup?()
            try await timetable.clearSessionAndCache {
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
