import XCTest
@testable import UPCPocket

@MainActor
final class DiagnosticsTests: XCTestCase {
    private func makeDirectories() -> (root: URL, exports: URL, cleanup: () -> Void) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("upcpocket-diag-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("records", isDirectory: true)
        let exports = base.appendingPathComponent("exports", isDirectory: true)
        return (root, exports, {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: base)
        })
    }

    func testDisabledByDefaultDropsEventsAndClearsLeftoverFiles() async throws {
        let suite = "DiagnosticsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirs = makeDirectories()
        defer { dirs.cleanup() }

        try FileManager.default.createDirectory(at: dirs.root, withIntermediateDirectories: true)
        let leftover = dirs.root.appendingPathComponent("events.jsonl")
        try "{}".write(to: leftover, atomically: true, encoding: .utf8)

        let model = DiagnosticSettingsModel(
            defaults: defaults,
            rootDirectory: dirs.root,
            exportDirectory: dirs.exports
        )
        XCTAssertFalse(model.enabled)

        model.record(module: .timetable, action: .queryComplete, result: .ok, itemCount: 5)
        await model.flushPendingWrites()
        XCTAssertEqual(model.recordCount, 0)

        await model.restore()
        XCTAssertFalse(model.enabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
    }

    func testEnabledRecordsSanitizedReportAndExportAndBounds() async throws {
        let suite = "DiagnosticsTests.Export.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirs = makeDirectories()
        defer { dirs.cleanup() }

        var fakeClock: Int64 = 1_765_000_000_000
        let model = DiagnosticSettingsModel(
            defaults: defaults,
            rootDirectory: dirs.root,
            exportDirectory: dirs.exports,
            nowMillis: { fakeClock }
        )
        await model.setEnabled(true)
        XCTAssertTrue(model.enabled)

        model.record(module: .timetable, action: .queryComplete, result: .ok, itemCount: 7)
        fakeClock += 1_000
        model.record(
            module: .card,
            action: .queryFail,
            result: .fail,
            reason: .network,
            httpStatus: 999,
            durationMs: 1200
        )
        await model.flushPendingWrites()

        let report = await model.buildSanitizedReport(windowSize: CGSize(width: 390, height: 844))
        let reportText = try XCTUnwrap(report)
        XCTAssertTrue(reportText.contains("schemaVersion=1"))
        XCTAssertTrue(reportText.contains("records=2"))
        XCTAssertTrue(reportText.contains("CARD QUERY_FAIL FAIL reason=NETWORK durationMs=1200"))
        // Out-of-range HTTP status 999 must be stripped.
        XCTAssertFalse(reportText.contains("999"))
        XCTAssertTrue(reportText.contains("No URLs, query strings, headers"))

        let exportedCandidate = await model.exportReportFile(windowSize: CGSize(width: 390, height: 844))
        let exportedURL = try XCTUnwrap(exportedCandidate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))
    }

    func testMalformedLinesAndExpiredRecordsAreCompactedOut() async throws {
        let suite = "DiagnosticsTests.Compact.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirs = makeDirectories()
        defer { dirs.cleanup() }

        let now: Int64 = 1_765_100_000_000
        try FileManager.default.createDirectory(at: dirs.root, withIntermediateDirectories: true)
        let expiredMillis = now - DiagnosticStorage.maxAgeMillis - 60_000
        let rawLines = [
            "not-json-at-all",
            "{\"schemaVersion\":1,\"timestampEpochMillis\":\(expiredMillis),\"module\":\"POWER\",\"action\":\"QUERY_COMPLETE\",\"result\":\"OK\"}",
            "{\"schemaVersion\":1,\"timestampEpochMillis\":\(now - 5_000),\"module\":\"POWER\",\"action\":\"QUERY_FAIL\",\"result\":\"FAIL\",\"reason\":\"STORAGE\",\"extraSecret\":\"do-not-leak\"}",
        ].joined(separator: "\n") + "\n"
        try rawLines.write(
            to: dirs.root.appendingPathComponent("events.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        defaults.set(true, forKey: "diagnostics.enabled")
        let model = DiagnosticSettingsModel(
            defaults: defaults,
            rootDirectory: dirs.root,
            exportDirectory: dirs.exports,
            nowMillis: { now }
        )
        await model.restore()
        XCTAssertEqual(model.recordCount, 1)

        let reportCandidate = await model.buildSanitizedReport()
        let report = try XCTUnwrap(reportCandidate)
        XCTAssertTrue(report.contains("records=1"))
        XCTAssertFalse(report.contains("do-not-leak"))
        XCTAssertFalse(report.contains("extraSecret"))
    }

    func testClearForAccountChangeWipesEventsAndExportFiles() async throws {
        let suite = "DiagnosticsTests.AccountClear.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirs = makeDirectories()
        defer { dirs.cleanup() }

        let model = DiagnosticSettingsModel(
            defaults: defaults,
            rootDirectory: dirs.root,
            exportDirectory: dirs.exports
        )
        await model.setEnabled(true)
        model.record(module: .grades, action: .queryComplete, result: .ok, itemCount: 4)
        await model.flushPendingWrites()

        let exportedCandidate = await model.exportReportFile()
        let exportedURL = try XCTUnwrap(exportedCandidate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))

        try await model.clearForAccountChange()
        XCTAssertFalse(model.cleanupPending)
        XCTAssertEqual(model.recordCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: exportedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dirs.root.appendingPathComponent("events.jsonl").path))
    }

    func testFailedClearForAccountChangeMarksCleanupPendingAndBlocksExports() async throws {
        let suite = "DiagnosticsTests.AccountClearFail.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let dirs = makeDirectories()
        defer { dirs.cleanup() }

        let model = DiagnosticSettingsModel(
            defaults: defaults,
            rootDirectory: dirs.root,
            exportDirectory: dirs.exports
        )
        await model.setEnabled(true)
        model.record(module: .card, action: .queryComplete, result: .ok, itemCount: 1)
        await model.flushPendingWrites()
        XCTAssertTrue(FileManager.default.fileExists(atPath: dirs.root.appendingPathComponent("events.jsonl").path))

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dirs.root.path)
        do {
            try await model.clearForAccountChange()
            XCTFail("Expected cleanup error when events file cannot be removed")
        } catch SchoolAccountError.cleanup {
            XCTAssertTrue(model.cleanupPending)
        }

        let blockedReport = await model.buildSanitizedReport()
        XCTAssertNil(blockedReport)
        let blockedExport = await model.exportReportFile()
        XCTAssertNil(blockedExport)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirs.root.path)
        try await model.clearForAccountChange()
        XCTAssertFalse(model.cleanupPending)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dirs.root.appendingPathComponent("events.jsonl").path))
    }
}
