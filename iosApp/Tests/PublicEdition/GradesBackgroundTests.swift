import Foundation
import UPCPocketKit
import XCTest
@testable import UPCPocket

@MainActor
final class GradesBackgroundTests: XCTestCase {
    func testFilterChangesRetainReportIdentityButRequireNewResults() {
        let report = NSObject()
        func query(generation: Int = 1, term: String = "", nature: String = "",
                   band: String = "", includedOnly: Bool = false, details: Bool = false) -> GradesPresentationQuery {
            GradesPresentationQuery(
                reportID: ObjectIdentifier(report), generation: generation, termKey: term,
                nature: nature, bandKey: band, includedOnly: includedOnly, showDetails: details
            )
        }

        let initial = query()
        for changed in [query(term: "2025-2026|1"), query(nature: "必修"), query(band: "90–100"),
                        query(includedOnly: true), query(details: true)] {
            XCTAssertTrue(initial.isSameReport(as: changed))
            XCTAssertNotEqual(initial, changed)
        }
        XCTAssertFalse(initial.isSameReport(as: query(generation: 2)))
    }

    func testSnapshotPreparationChecksVersionAndPreservesMetadata() {
        let term = GradesTerm(year: "2025-2026", term: "1")
        let report = GradesReport(index: GradesIndex(terms: [term], currentTerm: term), terms: [
            GradesTermResult(term: term, state: .failed, rows: [], error: .network, fetchedAtEpochMillis: nil)
        ])
        let snapshot = GradesSnapshot.from(report: report, accountVersion: "active", savedAtEpochMillis: 100)

        guard case .wrongAccount = GradesSnapshotRestoreResult(.loaded(snapshot), accountVersion: "other") else {
            return XCTFail("An unrelated account snapshot was accepted")
        }
        guard case .loaded(let restored, let timestamp, let incomplete) =
                GradesSnapshotRestoreResult(.loaded(snapshot), accountVersion: "active") else {
            return XCTFail("The matching account snapshot did not restore")
        }
        XCTAssertEqual(timestamp, 100)
        XCTAssertTrue(incomplete)
        XCTAssertEqual(restored.value.terms.first?.error?.name, "NETWORK")
    }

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
