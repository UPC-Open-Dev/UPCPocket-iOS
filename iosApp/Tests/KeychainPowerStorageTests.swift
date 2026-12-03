import Security
import XCTest
@testable import UPCPocket

@MainActor
final class KeychainPowerStorageTests: XCTestCase {
    func testSaveOnlyUsesDeviceKeychainAndClearRemovesTheItem() async throws {
        try await withStorage { storage, directory, service in
            let missing = await storage.read()
            XCTAssertEqual(missing, .failure(.cacheMissing))

            let saved = try await storage.save(building: " 测试楼 ", room: " A101 ", kwh: "12.500").get()
            let restored = try await KeychainPowerStorage(legacyDirectory: directory, service: service).read().get()
            XCTAssertEqual(restored.building, "测试楼")
            XCTAssertEqual(restored.room, "A101")
            XCTAssertEqual(restored.kwh, "12.500")
            XCTAssertEqual(restored.recordedAt.timeIntervalSince1970,
                           saved.recordedAt.timeIntervalSince1970, accuracy: 0.0005)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])

            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "last-reading",
                kSecReturnAttributes as String: true,
            ]
            var result: CFTypeRef?
            XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
            let attributes = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                           kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
            XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)

            try await storage.clear().get()
            let cleared = await storage.read()
            XCTAssertEqual(cleared, .failure(.cacheMissing))
            try await storage.clear().get()
        }
    }

    func testLegacyRecordsMigrateAndCannotReplaceAnExistingKeychainRecord() async throws {
        try await withStorage { storage, directory, _ in
            let legacy = directory.appending(path: "power.json")
            let pending = directory.appending(path: "power.pending")
            let fixture = Data(#"{"building":"测试楼","room":"A101","kwh":"0.125","recordedAtEpochMillis":1700000000123}"#.utf8)
            try fixture.write(to: legacy)
            try fixture.write(to: pending)

            let migrated = try await storage.read().get()
            XCTAssertEqual(migrated.room, "A101")
            XCTAssertEqual(migrated.kwh, "0.125")
            XCTAssertEqual(migrated.recordedAt, Date(timeIntervalSince1970: 1_700_000_000.123))
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))

            _ = try await storage.save(building: "测试楼", room: "B202", kwh: "10").get()
            try fixture.write(to: legacy)
            let newest = try await storage.read().get()
            XCTAssertEqual(newest.room, "B202")
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        }
    }

    func testInvalidValuesAndDamagedLegacyRecordsAreNeverSaved() async throws {
        try await withStorage { storage, directory, _ in
            let invalid = await storage.save(building: "测试楼", room: "A101", kwh: "1.0001")
            XCTAssertEqual(invalid, .failure(.invalidInput))

            let legacy = directory.appending(path: "power.json")
            try Data("corrupted".utf8).write(to: legacy)
            let damaged = await storage.read()
            XCTAssertEqual(damaged, .failure(.storage))
            XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))

            try await storage.clear().get()
            let cleared = await storage.read()
            XCTAssertEqual(cleared, .failure(.cacheMissing))
        }
    }

    func testChangesReportFailureAndKeepRecordWhenLegacyCleanupCannotComplete() async throws {
        try await withStorage { storage, directory, _ in
            let saved = try await storage.save(building: "测试楼", room: "A101", kwh: "0").get()
            let unexpectedDirectory = directory.appending(path: "power.json", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: unexpectedDirectory, withIntermediateDirectories: false)
            let clear = await storage.clear()
            guard case .failure(.storage) = clear else {
                return XCTFail("异常的旧路径应保留并报告清除失败")
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: unexpectedDirectory.path))
            let replacement = await storage.save(building: "测试楼", room: "B202", kwh: "1")
            XCTAssertEqual(replacement, .failure(.storage))

            try FileManager.default.removeItem(at: unexpectedDirectory)
            let retained = try await storage.read().get()
            XCTAssertEqual(retained.room, saved.room)
            XCTAssertEqual(retained.kwh, saved.kwh)
            XCTAssertEqual(retained.recordedAt.timeIntervalSince1970,
                           saved.recordedAt.timeIntervalSince1970, accuracy: 0.0005)
            try await storage.clear().get()
        }
    }

    private func withStorage(
        _ run: (KeychainPowerStorage, URL, String) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let service = "com.upcpocket.ios.tests.power.\(UUID().uuidString)"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let storage = KeychainPowerStorage(legacyDirectory: directory, service: service)
        do {
            try await run(storage, directory, service)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            _ = await storage.clear()
            throw error
        }
        try FileManager.default.removeItem(at: directory)
        try await storage.clear().get()
    }
}
