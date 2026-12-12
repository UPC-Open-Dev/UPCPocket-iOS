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

    private func reportForFilters(course: String = "测量学") -> GradesReport {
        let term = GradesTerm(year: "2025-2026", term: "1")
        let row = GradesCourse(
            term: term, ordinal: 0, name: course, scoreText: "90", creditsText: "3",
            nature: "必修", examType: nil, band: .score90100, pendingReason: nil
        )
        return GradesReport(index: GradesIndex(terms: [term], currentTerm: term), terms: [
            GradesTermResult(term: term, state: .loaded, rows: [row], error: nil, fetchedAtEpochMillis: nil)
        ])
    }

    func testLateEmptyFilterCannotReplaceRowsOrSummaryAfterSwitchingBack() async throws {
        let report = ImmutableGradesReport(value: reportForFilters())
        func query(_ nature: String) -> GradesPresentationQuery {
            GradesPresentationQuery(
                reportID: ObjectIdentifier(report.value), generation: 1, termKey: "", nature: nature,
                bandKey: "", includedOnly: false, showDetails: true
            )
        }
        let a = query("必修"), b = query("选修")
        let worker = GradesPresentationWorker.shared
        let first = await worker.compute(a, report: report, knownNatures: nil)
        XCTAssertEqual(first.matching(a)?.gradeRows.map(\.name), ["测量学"])
        XCTAssertEqual(first.matching(a)?.summary.includedCount, 1)

        var cache = GradesPresentationCache()
        cache.store(first, for: a)
        let pause = GradesPause()
        let delayed = Task {
            let result = await worker.compute(b, report: report, knownNatures: first.natures)
            await pause.hold()
            return result
        }
        await fulfillment(of: [pause.started], timeout: 5)
        // Keep the controls, but do not render A's metrics or rows for B.
        XCTAssertTrue(first.query.isSameReport(as: b))
        XCTAssertNil(first.matching(b))
        XCTAssertNil(cache.matching(b))
        XCTAssertEqual(cache.matching(a)?.summary.includedCount, 1)
        let latest = await worker.compute(a, report: report, knownNatures: first.natures)
        pause.release()
        let late = await delayed.value
        XCTAssertTrue(try XCTUnwrap(late.matching(b)).gradeRows.isEmpty)
        XCTAssertNil(late.matching(a))
        cache.store(late, for: a)
        XCTAssertNil(cache.matching(b))
        XCTAssertEqual(cache.matching(a)?.gradeRows.map(\.name), ["测量学"])
        XCTAssertEqual(latest.matching(a)?.gradeRows.map(\.name), ["测量学"])
        XCTAssertEqual(latest.matching(a)?.summary.includedCount, 1)
    }

    func testRapidFilterReturnRequiresTheEntireQueryAndSameReport() async throws {
        let report = ImmutableGradesReport(value: reportForFilters())
        let other = ImmutableGradesReport(value: reportForFilters(course: "大学物理"))
        func query(
            _ nature: String, reportID: ObjectIdentifier? = nil, generation: Int = 1,
            term: String = "", band: String = "", included: Bool = false, details: Bool = true
        ) -> GradesPresentationQuery {
            GradesPresentationQuery(
                reportID: reportID ?? ObjectIdentifier(report.value), generation: generation,
                termKey: term, nature: nature, bandKey: band, includedOnly: included, showDetails: details
            )
        }
        let a = query("必修"), b = query("选修")
        let worker = GradesPresentationWorker.shared
        var cache = GradesPresentationCache()
        let first = await worker.compute(a, report: report, knownNatures: nil)
        cache.store(first, for: a)
        XCTAssertNil(cache.matching(b))
        let second = await worker.compute(b, report: report, knownNatures: first.natures)
        cache.store(second, for: b)
        XCTAssertTrue(try XCTUnwrap(cache.matching(b)).gradeRows.isEmpty)
        let returned = try XCTUnwrap(cache.matching(a))
        XCTAssertEqual(returned.gradeRows.map(\.name), ["测量学"])
        XCTAssertEqual(returned.summary.includedCount, 1)
        let switched = query("必修", reportID: ObjectIdentifier(other.value))
        for changed in [
            switched, query("必修", generation: 2), query("必修", term: "2025-2026|1"),
            query("必修", band: "90–100"), query("必修", included: true), query("必修", details: false)
        ] {
            XCTAssertNil(cache.matching(changed))
        }
        let newReport = await worker.compute(switched, report: other, knownNatures: nil)
        cache.store(newReport, for: switched)
        cache.store(first, for: switched)
        XCTAssertNil(cache.matching(a))
        XCTAssertNil(cache.matching(b))
        XCTAssertEqual(cache.matching(switched)?.gradeRows.map(\.name), ["大学物理"])
    }

    func testClearCacheWhileConvertingSnapshot() async throws {
        try await checkInterruptedConversion(switchAccount: false)
    }

    func testSwitchAccountWhileConvertingSnapshot() async throws {
        try await checkInterruptedConversion(switchAccount: true)
    }

    private func checkInterruptedConversion(switchAccount: Bool) async throws {
        let vault = BackgroundTestAccountVault()
        let credential = SchoolAccountCredential(username: "2207010101", password: "synthetic")
        vault.record = SchoolAccountRecord(credential: credential, version: "before")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let disk = PausedGradesStorage()
        let pause = GradesPause()
        let model = GradesModel(snapshotStore: disk, prepareSnapshot: { result, version in
            if version == "before" { await pause.hold() }
            return GradesSnapshotRestoreResult(result, accountVersion: version)
        })
        model.restore(account: account)
        let oldTask = try XCTUnwrap(model.restoreRequest?.task)
        await disk.waitForRead()
        let report = reportForFilters()
        disk.resume(.loaded(.from(report: report, accountVersion: "before", savedAtEpochMillis: 101)))
        await fulfillment(of: [pause.started], timeout: 5)
        XCTAssertTrue(model.restoringCache)
        let generation = model.filterGeneration
        if switchAccount {
            vault.record = SchoolAccountRecord(credential: credential, version: "after")
            account.restore()
            model.restore(account: account)
            let newTask = try XCTUnwrap(model.restoreRequest?.task)
            await disk.waitForRead()
            let replacement = reportForFilters(course: "大学物理")
            disk.resume(.loaded(.from(report: replacement, accountVersion: "after", savedAtEpochMillis: 202)))
            await newTask.value
        } else {
            await model.clearCache()
        }
        pause.release()
        await oldTask.value
        XCTAssertFalse(model.restoringCache)
        XCTAssertNotEqual(model.filterGeneration, generation)
        XCTAssertNil(model.restoreRequest)
        if switchAccount {
            XCTAssertEqual(model.presentedReport?.terms.first?.rows.first?.name, "大学物理")
            XCTAssertEqual(model.syncedAtEpochMillis, 202)
            XCTAssertEqual(model.cacheStatus, .ready(savedAtEpochMillis: 202, incomplete: false))
        } else {
            XCTAssertTrue(disk.cleared)
            XCTAssertNil(model.presentedReport)
            XCTAssertNil(model.syncedAtEpochMillis)
            XCTAssertEqual(model.cacheStatus, .missing)
        }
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

@MainActor
private final class GradesPause {
    let started = XCTestExpectation(description: "Grade work suspended")
    private var continuation: CheckedContinuation<Void, Never>?

    func hold() async {
        await withCheckedContinuation {
            continuation = $0
            started.fulfill()
        }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}
