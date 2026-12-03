import Foundation
import Security

/// The App stores its single record in the device Keychain. The old KMP JSON is read only for migration.
@MainActor
struct KeychainPowerStorage: PowerStorage {
    private static let maximumRecordBytes = 16 * 1024

    private let legacyDirectory: URL?
    private let service: String

    init(
        legacyDirectory: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("UPCPocketKit", isDirectory: true),
        service: String = "com.upcpocket.ios.power"
    ) {
        self.legacyDirectory = legacyDirectory
        self.service = service
    }

    func read() async -> Result<PowerEntry, PocketIssue> {
        do {
            guard let entry = try loadOrMigrate() else { return .failure(.cacheMissing) }
            return .success(entry)
        } catch {
            return .failure(.storage)
        }
    }

    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        let milliseconds = (Date.now.timeIntervalSince1970 * 1000).rounded(.down)
        let entry = PowerEntry(
            building: building.trimmingCharacters(in: .whitespacesAndNewlines),
            room: room.trimmingCharacters(in: .whitespacesAndNewlines),
            kwh: kwh.trimmingCharacters(in: .whitespacesAndNewlines),
            recordedAt: Date(timeIntervalSince1970: milliseconds / 1000)
        )
        guard Self.isValid(entry) else { return .failure(.invalidInput) }
        do {
            _ = try loadOrMigrate()
            try writeKeychain(entry)
            return .success(entry)
        } catch {
            return .failure(.storage)
        }
    }

    func clear() async -> Result<Void, PocketIssue> {
        do {
            // Clear the migration source first, so an interrupted clear cannot restore it later.
            try clearLegacy()
            let status = SecItemDelete(keychainQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { return .failure(.storage) }
            return .success(())
        } catch {
            return .failure(.storage)
        }
    }

    private func loadOrMigrate() throws -> PowerEntry? {
        if let data = try readKeychain() {
            let entry = try decode(data)
            try clearLegacy()
            return entry
        }
        guard let data = try readLegacy() else {
            try clearLegacy()
            return nil
        }
        let entry = try decode(data)
        // Keep the older copy until the Keychain has accepted the new item.
        try writeKeychain(entry)
        try clearLegacy()
        return entry
    }

    private var keychainQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "last-reading",
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func readKeychain() throws -> Data? {
        var query = keychainQuery
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw PocketIssue.storage }
        return data
    }

    private func writeKeychain(_ entry: PowerEntry) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let attributes: [String: Any] = [
            kSecValueData as String: try encoder.encode(entry),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(keychainQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw PocketIssue.storage }
        let item = keychainQuery.merging(attributes) { _, value in value }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw PocketIssue.storage }
    }

    private func readLegacy() throws -> Data? {
        guard let legacyDirectory else { throw PocketIssue.storage }
        do {
            let file = try FileHandle(forReadingFrom: legacyDirectory.appending(path: "power.json"))
            defer { try? file.close() }
            return try file.read(upToCount: Self.maximumRecordBytes + 1) ?? Data()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func clearLegacy() throws {
        guard let legacyDirectory else { throw PocketIssue.storage }
        for name in ["power.pending", "power.json"] {
            let file = legacyDirectory.appending(path: name)
            do {
                let properties = try file.resourceValues(forKeys: [.isRegularFileKey])
                guard properties.isRegularFile == true else { throw PocketIssue.storage }
                try FileManager.default.removeItem(at: file)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                continue
            }
        }
    }

    private func decode(_ data: Data) throws -> PowerEntry {
        guard data.count <= Self.maximumRecordBytes else { throw PocketIssue.storage }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let entry = try decoder.decode(PowerEntry.self, from: data)
        guard Self.isValid(entry) else { throw PocketIssue.storage }
        return entry
    }

    private static func isValid(_ entry: PowerEntry) -> Bool {
        validTarget(entry.building) && validTarget(entry.room)
            && entry.kwh.range(of: #"\A(?:0|[1-9][0-9]{0,6})(?:\.[0-9]{1,3})?\z"#, options: .regularExpression) != nil
            && entry.recordedAt.timeIntervalSince1970 > 0
    }

    private static func validTarget(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf16.count <= 80
            && !value.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
    }
}
