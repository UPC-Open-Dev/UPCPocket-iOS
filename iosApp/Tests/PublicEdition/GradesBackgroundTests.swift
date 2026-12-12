import Foundation
import UPCPocketKit
import XCTest
@testable import UPCPocket

@MainActor
final class GradesBackgroundTests: XCTestCase {
    func testBackgroundGradeRestoreCannotRepublishClearedAccount() async throws {
        let vault = BackgroundTestAccountVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010101", password: "synthetic"),
            version: "before"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let disk = PausedGradesStorage()
        let model = GradesModel(snapshotStore: disk)
        model.restore(account: account)
        await disk.waitForRead()
        XCTAssertTrue(model.restoringCache)

        let term = GradesTerm(year: "2025-2026", term: "1")
        let old = GradesSnapshot.from(
            report: GradesReport(index: GradesIndex(terms: [term], currentTerm: term), terms: [
                GradesTermResult(term: term, state: .loaded, rows: [], error: nil, fetchedAtEpochMillis: nil)
            ]),
            accountVersion: "before", savedAtEpochMillis: 1_700_000_050_000
        )
        try await model.clearForAccountChange()
        disk.resume(.loaded(old))
        await Task.yield()
        XCTAssertTrue(disk.cleared)
        XCTAssertFalse(model.restoringCache)
        XCTAssertNil(model.presentedReport)
        XCTAssertEqual(model.cacheStatus, .idle)
    }
}

@MainActor
private final class PausedGradesStorage: GradesSnapshotStorage {
    private var read: CheckedContinuation<GradesSnapshotLoadResult, Never>?
    private var waitingForRead: CheckedContinuation<Void, Never>?
    var restoresInBackground: Bool { true }
    private(set) var cleared = false

    func load() -> GradesSnapshotLoadResult { .missing }
    func save(_ snapshot: GradesSnapshot) throws {}
    func clear() throws { cleared = true }
    func loadAsync() async -> GradesSnapshotLoadResult {
        await withCheckedContinuation {
            read = $0
            waitingForRead?.resume()
            waitingForRead = nil
        }
    }
    func waitForRead() async {
        if read != nil { return }
        await withCheckedContinuation { waitingForRead = $0 }
    }
    func resume(_ result: GradesSnapshotLoadResult) {
        read?.resume(returning: result)
        read = nil
    }
}


@MainActor
private final class BackgroundTestAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}
