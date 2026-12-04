import XCTest
import UPCPocketKit
@testable import UPCPocket

@MainActor
final class GradesTests: XCTestCase {
    func testServiceSearchAndOfficialPin() throws {
        let suite = "GradesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["scores"], forKey: "pinnedCampusServices")
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.pinned.map(\.id), ["scores"])
        let grades = try XCTUnwrap(directory.filtered(category: .study, query: "成绩查询").first)
        XCTAssertEqual(grades.id, "grades")
        guard case .grades = grades.route else { return XCTFail("应打开原生成绩") }
        directory.togglePin(grades)
        XCTAssertEqual(directory.pinned.map(\.id), ["scores", "grades"])
    }

    func testLateBeginIsEndedAfterClear() async {
        let service = FakeGradesService()
        service.delayBegin = true
        let model = GradesModel(service: service)
        let task = Task { await model.start() }
        while service.beginContinuation == nil { await Task.yield() }
        model.clear()
        service.beginContinuation?.resume(returning: .success(service.makeAttempt()))
        await task.value
        XCTAssertNil(model.attempt)
        XCTAssertNil(model.report)
        XCTAssertEqual(service.endCount, 1)
    }

    func testLateVerificationCannotStartSync() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let task = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        model.clear()
        service.verifyContinuation?.resume(returning: .success(()))
        await task.value
        await model.sheetDismissed(id: id)
        XCTAssertNil(model.report)
        XCTAssertNil(model.attempt)
        XCTAssertEqual(service.syncCount, 0)
    }

    func testDismissalStartsSyncAndLateReportIsDiscarded() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        XCTAssertNil(model.attempt)
        XCTAssertTrue(model.busy)
        XCTAssertEqual(service.syncCount, 0)
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        model.clear()
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNil(model.report)
        XCTAssertFalse(model.busy)
    }

    func testSyntheticReportIsPublishedAfterSync() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.terms.count, 2)
        XCTAssertEqual(report.terms[0].state.name, "LOADED")
        XCTAssertEqual(report.terms[1].state.name, "FAILED")
        XCTAssertEqual(report.select(year: nil, term: nil, nature: nil, band: nil, includedOnly: false).rows.count, 0)
        model.clear()
        XCTAssertNil(model.report)
    }

    func testOldSheetDisappearanceCannotStartNewAttempt() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        await model.start()
        let oldID = try XCTUnwrap(model.attempt?.id)
        let oldVerify = Task { await model.complete(id: oldID, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await oldVerify.value
        model.clear()
        service.verifyContinuation = nil
        await model.start()
        let newID = try XCTUnwrap(model.attempt?.id)
        let newVerify = Task { await model.complete(id: newID, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await newVerify.value
        await model.sheetDismissed(id: oldID)
        XCTAssertEqual(service.syncCount, 0)
        let sync = Task { await model.sheetDismissed(id: newID) }
        while service.syncContinuation == nil { await Task.yield() }
        await model.sheetDismissed(id: newID)
        XCTAssertEqual(service.syncCount, 1)
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNotNil(model.report)
    }

    private func fixtureReport() -> GradesReport {
        let first = GradesTerm(year: "fixture", term: "1")
        let second = GradesTerm(year: "fixture", term: "2")
        return GradesReport(index: GradesIndex(terms: [first, second], currentTerm: first), terms: [
            GradesTermResult(term: first, state: .loaded, rows: [], error: nil, fetchedAtEpochMillis: nil),
            GradesTermResult(term: second, state: .failed, rows: [], error: .network, fetchedAtEpochMillis: nil)
        ])
    }
}

@MainActor
private final class FakeGradesService: GradesService {
    var delayBegin = false
    var beginContinuation: CheckedContinuation<Result<GradesAttempt, PocketIssue>, Never>?
    var verifyContinuation: CheckedContinuation<Result<Void, PocketIssue>, Never>?
    var syncContinuation: CheckedContinuation<Result<GradesReport, PocketIssue>, Never>?
    var syncCount = 0
    var endCount = 0
    func begin() async -> Result<GradesAttempt, PocketIssue> {
        if delayBegin { return await withCheckedContinuation { beginContinuation = $0 } }
        return .success(makeAttempt())
    }
    func makeAttempt() -> GradesAttempt {
        let web = SchoolLogin(url: URL(string: "https://fixture.invalid")!, allowsNavigation: { _ in false },
                              isLandingPage: { _ in false }, complete: { _, _ in .failure(.unexpected) }, cancel: {})
        return GradesAttempt(web: web, verify: { _, _ in
            await withCheckedContinuation { self.verifyContinuation = $0 }
        }, sync: {
            self.syncCount += 1
            return await withCheckedContinuation { self.syncContinuation = $0 }
        }, end: { self.endCount += 1 })
    }
}
