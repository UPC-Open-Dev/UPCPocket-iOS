import CryptoKit
import Dispatch
import Foundation
import Security
import UPCPocketKit

@MainActor
protocol GradesSnapshotKeyVault {
    func readKey() throws -> SymmetricKey?
    func writeKey(_ key: SymmetricKey) throws
}

enum GradesSnapshotKeychainError: Error {
    case unavailable
    case corrupted
}

struct KeychainGradesSnapshotKeyVault: GradesSnapshotKeyVault, Sendable {
    private let service: String
    private let account: String

    nonisolated init(
        service: String = "com.upcpocket.ios.grades-snapshot-key.v1",
        account: String = "grades-key"
    ) {
        self.service = service
        self.account = account
    }

    nonisolated private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    nonisolated func readKey() throws -> SymmetricKey? {
        var request = baseQuery
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw GradesSnapshotKeychainError.unavailable }
        guard let data = value as? Data, data.count == 32 else {
            throw GradesSnapshotKeychainError.corrupted
        }
        return SymmetricKey(data: data)
    }

    nonisolated func writeKey(_ key: SymmetricKey) throws {
        let data = key.withUnsafeBytes { Data($0) }
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = baseQuery
            attributes.merge(update) { _, new in new }
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw GradesSnapshotKeychainError.unavailable }
        } else if status != errSecSuccess {
            throw GradesSnapshotKeychainError.unavailable
        }
    }
}

struct GradesSnapshotTerm: Codable, Equatable, Sendable {
    let year: String
    let term: String

    var key: String { "\(year)|\(term)" }

    var isValidTokenPair: Bool {
        Self.isValidToken(year) && Self.isValidToken(term)
    }

    private static func isValidToken(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && value.count <= 64
            && !value.contains("|")
            && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

struct GradesSnapshotCourse: Codable, Equatable, Sendable {
    let year: String
    let term: String
    let ordinal: Int32
    let name: String
    let scoreText: String?
    let creditsText: String?
    let nature: String?
    let examType: String?
    let bandName: String?
    let pendingReason: String?
}

struct GradesSnapshotTermResult: Codable, Equatable, Sendable {
    let term: GradesSnapshotTerm
    let stateName: String
    let rows: [GradesSnapshotCourse]
    let errorName: String?
    let fetchedAtEpochMillis: Int64?
}

struct GradesSnapshot: Codable, Equatable, Sendable {
    // The first payload version did not distinguish native and web authorization.
    static let currentVersion = 2
    private static let maxTerms = 200
    private static let maxCoursesPerTerm = 2000

    let version: Int
    let accountVersion: String
    let savedAtEpochMillis: Int64
    let terms: [GradesSnapshotTerm]
    let currentTerm: GradesSnapshotTerm?
    let results: [GradesSnapshotTermResult]
    let lastSyncIncomplete: Bool

    var isIncomplete: Bool {
        lastSyncIncomplete || results.count != terms.count || results.contains { $0.stateName != "LOADED" }
    }

    func isValid() -> Bool {
        guard version == Self.currentVersion,
              !accountVersion.isEmpty,
              savedAtEpochMillis >= 0,
              !terms.isEmpty, terms.count <= Self.maxTerms else {
            return false
        }
        guard terms.allSatisfy(\.isValidTokenPair) else { return false }
        let termKeys = terms.map(\.key)
        guard Set(termKeys).count == termKeys.count else { return false }
        if let currentTerm, !termKeys.contains(currentTerm.key) { return false }
        guard results.count <= terms.count else { return false }
        let resultKeys = results.map(\.term.key)
        guard Set(resultKeys).count == resultKeys.count else { return false }
        let termKeySet = Set(termKeys)
        guard resultKeys.allSatisfy({ termKeySet.contains($0) }) else { return false }
        let validStates: Set<String> = ["LOADED", "FAILED", "NOT_REQUESTED"]
        return results.allSatisfy { result in
            validStates.contains(result.stateName)
                && result.rows.count <= Self.maxCoursesPerTerm
                && (result.fetchedAtEpochMillis.map { $0 >= 0 } ?? true)
                && result.rows.allSatisfy { $0.year == result.term.year && $0.term == result.term.term }
        }
    }

    func toGradesReport() -> GradesReport {
        let kotlinTerms = terms.map { GradesTerm(year: $0.year, term: $0.term) }
        let kotlinCurrent = currentTerm.map { GradesTerm(year: $0.year, term: $0.term) }
        let byKey = Dictionary(results.map { ($0.term.key, $0) }, uniquingKeysWith: { _, latest in latest })
        let termResults = zip(terms, kotlinTerms).map { term, kTerm -> GradesTermResult in
            guard let item = byKey[term.key] else {
                return GradesTermResult(term: kTerm, state: .notRequested, rows: [], error: nil, fetchedAtEpochMillis: nil)
            }
            let state: GradesTermState = switch item.stateName {
            case "LOADED": .loaded
            case "FAILED": .failed
            default: .notRequested
            }
            let rows = item.rows.map { row in
                GradesCourse(
                    term: kTerm,
                    ordinal: row.ordinal,
                    name: row.name,
                    scoreText: row.scoreText,
                    creditsText: row.creditsText,
                    nature: row.nature,
                    examType: row.examType,
                    band: Self.band(named: row.bandName),
                    pendingReason: row.pendingReason
                )
            }
            return GradesTermResult(
                term: kTerm,
                state: state,
                rows: rows,
                error: Self.pocketError(named: item.errorName),
                fetchedAtEpochMillis: item.fetchedAtEpochMillis.map { KotlinLong(longLong: $0) }
            )
        }
        return GradesReport(
            index: GradesIndex(terms: kotlinTerms, currentTerm: kotlinCurrent),
            terms: termResults
        )
    }

    static func from(
        report: GradesReport,
        accountVersion: String,
        savedAtEpochMillis: Int64,
        lastSyncIncomplete: Bool? = nil
    ) -> GradesSnapshot {
        let terms = report.index.terms.map { GradesSnapshotTerm(year: $0.year, term: $0.term) }
        let currentTerm = report.index.currentTerm.map { GradesSnapshotTerm(year: $0.year, term: $0.term) }
        let results = report.terms.map { item in
            let sTerm = GradesSnapshotTerm(year: item.term.year, term: item.term.term)
            let rows = item.rows.map { row in
                GradesSnapshotCourse(
                    year: row.term.year,
                    term: row.term.term,
                    ordinal: row.ordinal,
                    name: row.name,
                    scoreText: row.scoreText,
                    creditsText: row.creditsText,
                    nature: row.nature,
                    examType: row.examType,
                    bandName: row.band?.name,
                    pendingReason: row.pendingReason
                )
            }
            return GradesSnapshotTermResult(
                term: sTerm,
                stateName: item.state.name,
                rows: rows,
                errorName: item.error?.name,
                fetchedAtEpochMillis: item.fetchedAtEpochMillis?.int64Value
            )
        }
        let incomplete = lastSyncIncomplete ?? report.terms.contains { $0.state.name != "LOADED" }
        return GradesSnapshot(
            version: currentVersion,
            accountVersion: accountVersion,
            savedAtEpochMillis: savedAtEpochMillis,
            terms: terms,
            currentTerm: currentTerm,
            results: results,
            lastSyncIncomplete: incomplete
        )
    }

    static func mergeReport(latest: GradesReport, retainingLoadedFrom prior: GradesReport?) -> (report: GradesReport, incomplete: Bool) {
        let incomplete = latest.terms.contains { $0.state.name != "LOADED" }
        guard let prior, incomplete else {
            return (latest, incomplete)
        }
        let priorLoadedByKey: [String: GradesTermResult] = Dictionary(
            prior.terms
                .filter { $0.state.name == "LOADED" }
                .map { ("\($0.term.year)|\($0.term.term)", $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let mergedTerms = latest.terms.map { item -> GradesTermResult in
            if item.state.name == "LOADED" { return item }
            let key = "\(item.term.year)|\(item.term.term)"
            return priorLoadedByKey[key] ?? item
        }
        return (GradesReport(index: latest.index, terms: mergedTerms), incomplete)
    }

    private static func band(named: String?) -> GradesBand? {
        switch named {
        case "SCORE_90_100": .score90100
        case "SCORE_80_89": .score8089
        case "SCORE_70_79": .score7079
        case "SCORE_60_69": .score6069
        case "SCORE_BELOW_60": .scoreBelow60
        default: nil
        }
    }

    private static func pocketError(named: String?) -> PocketError? {
        switch named {
        case "INVALID_INPUT": .invalidInput
        case "AUTH_REQUIRED": .authRequired
        case "LOGIN_IN_PROGRESS": .loginInProgress
        case "SUPERSEDED": .superseded
        case "CACHE_MISSING": .cacheMissing
        case "NETWORK": .network
        case "TIMEOUT": .timeout
        case "UPSTREAM": .upstream
        case "PROTOCOL": .protocol
        case "RESPONSE_TOO_LARGE": .responseTooLarge
        case "STORAGE": .storage
        default: nil
        }
    }
}

enum GradesSnapshotLoadResult: Equatable, Sendable {
    case missing
    case loaded(GradesSnapshot)
    case unreadable
}

// The report exposes read-only values. Kotlin synchronizes its lazy normalization.
struct ImmutableGradesReport: @unchecked Sendable {
    let value: GradesReport
}

enum GradesSnapshotRestoreResult: Sendable {
    case missing
    case unreadable
    case wrongAccount
    case loaded(report: ImmutableGradesReport, savedAtEpochMillis: Int64, incomplete: Bool)

    init(_ result: GradesSnapshotLoadResult, accountVersion: String) {
        switch result {
        case .missing: self = .missing
        case .unreadable: self = .unreadable
        case .loaded(let snapshot):
            guard snapshot.accountVersion == accountVersion else {
                self = .wrongAccount
                return
            }
            self = .loaded(
                report: ImmutableGradesReport(value: snapshot.toGradesReport()),
                savedAtEpochMillis: snapshot.savedAtEpochMillis,
                incomplete: snapshot.isIncomplete
            )
        }
    }
}

@MainActor
protocol GradesSnapshotStorage {
    var restoresInBackground: Bool { get }
    func load() -> GradesSnapshotLoadResult
    func save(_ snapshot: GradesSnapshot) throws
    func clear() throws
    func loadAsync() async -> GradesSnapshotLoadResult
    func saveAsync(_ snapshot: GradesSnapshot) async throws
    func clearAsync() async throws
}

extension GradesSnapshotStorage {
    var restoresInBackground: Bool { false }
    func loadAsync() async -> GradesSnapshotLoadResult { load() }
    func saveAsync(_ snapshot: GradesSnapshot) async throws { try save(snapshot) }
    func clearAsync() async throws { try clear() }
}

@MainActor
final class GradesSnapshotStore: GradesSnapshotStorage {
    private let files: EncryptedGradesFiles
    private let keyVault: (any GradesSnapshotKeyVault)?

    init(fileURL: URL? = nil, keyVault: (any GradesSnapshotKeyVault)? = nil) {
        let url = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketKit", isDirectory: true)
            .appendingPathComponent("grades", isDirectory: true)
            .appendingPathComponent("grades-snapshot-v1.json")
        files = EncryptedGradesFiles(fileURL: url)
        self.keyVault = keyVault
    }

    var restoresInBackground: Bool { keyVault == nil }

    func load() -> GradesSnapshotLoadResult {
        let vault = keyVault ?? KeychainGradesSnapshotKeyVault()
        return files.load(readKey: vault.readKey)
    }

    func save(_ snapshot: GradesSnapshot) throws {
        let vault = keyVault ?? KeychainGradesSnapshotKeyVault()
        try files.save(snapshot, readKey: vault.readKey, writeKey: vault.writeKey)
    }

    func clear() throws { try files.clear() }

    func loadAsync() async -> GradesSnapshotLoadResult {
        guard restoresInBackground else { return load() }
        let files = files
        return await withCheckedContinuation { continuation in
            EncryptedGradesFiles.queue.async {
                continuation.resume(returning: files.load(readKey: KeychainGradesSnapshotKeyVault().readKey))
            }
        }
    }

    func saveAsync(_ snapshot: GradesSnapshot) async throws {
        guard restoresInBackground else { try save(snapshot); return }
        let files = files
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            EncryptedGradesFiles.queue.async {
                let vault = KeychainGradesSnapshotKeyVault()
                continuation.resume(with: Result {
                    try files.save(snapshot, readKey: vault.readKey, writeKey: vault.writeKey)
                })
            }
        }
    }

    func clearAsync() async throws {
        guard restoresInBackground else { try clear(); return }
        let files = files
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            EncryptedGradesFiles.queue.async {
                continuation.resume(with: Result { try files.clear() })
            }
        }
    }
}

private struct EncryptedGradesFiles: Sendable {
    static let queue = DispatchSerialQueue(label: "com.upcpocket.ios.grades-snapshot", qos: .utility)
    private static let envelopeFormat = "upcpocket.grades.snapshot"
    private static let envelopeVersion = 1
    private static let maxBytes = 16 * 1024 * 1024

    private struct Envelope: Codable {
        let format: String
        let version: Int
        let ciphertext: String
    }

    let fileURL: URL?

    func load(readKey: () throws -> SymmetricKey?) -> GradesSnapshotLoadResult {
        guard let fileURL else { return .unreadable }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .missing }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let fileSize = attributes[.size] as? NSNumber, fileSize.intValue > Self.maxBytes {
                return .unreadable
            }
            let stored = try Data(contentsOf: fileURL)
            guard stored.count <= Self.maxBytes else { return .unreadable }
            let envelope = try JSONDecoder().decode(Envelope.self, from: stored)
            guard envelope.format == Self.envelopeFormat,
                  envelope.version == Self.envelopeVersion,
                  let sealedBytes = Data(base64Encoded: envelope.ciphertext),
                  sealedBytes.count <= Self.maxBytes,
                  let key = try readKey() else {
                return .unreadable
            }
            let box = try AES.GCM.SealedBox(combined: sealedBytes)
            let plaintext = try AES.GCM.open(box, using: key)
            guard plaintext.count <= Self.maxBytes else { return .unreadable }
            let snapshot = try JSONDecoder().decode(GradesSnapshot.self, from: plaintext)
            if snapshot.version == 1 { return .missing }
            return snapshot.isValid() ? .loaded(snapshot) : .unreadable
        } catch {
            return FileManager.default.fileExists(atPath: fileURL.path) ? .unreadable : .missing
        }
    }

    func save(_ snapshot: GradesSnapshot, readKey: () throws -> SymmetricKey?,
              writeKey: (SymmetricKey) throws -> Void) throws {
        guard snapshot.isValid(), let fileURL else { throw PocketIssue.storage }
        let plainData = try JSONEncoder().encode(snapshot)
        guard plainData.count <= Self.maxBytes else { throw PocketIssue.storage }

        let key: SymmetricKey
        if let existing = try readKey() {
            key = existing
        } else {
            let generated = SymmetricKey(size: .bits256)
            try writeKey(generated)
            key = generated
        }

        let sealed = try AES.GCM.seal(plainData, using: key)
        guard let combined = sealed.combined else { throw PocketIssue.storage }
        let envelope = Envelope(
            format: Self.envelopeFormat,
            version: Self.envelopeVersion,
            ciphertext: combined.base64EncodedString()
        )
        let stored = try JSONEncoder().encode(envelope)
        guard stored.count <= Self.maxBytes else { throw PocketIssue.storage }

        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var dirURL = directory
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        try? dirURL.setResourceValues(dirValues)

        try stored.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var targetURL = fileURL
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        try? targetURL.setResourceValues(fileValues)
    }

    func clear() throws {
        guard let fileURL else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    throw PocketIssue.storage
                }
            }
        }
    }
}
