import XCTest
import UPCPocketKit
@testable import UPCPocket

@MainActor
final class GradesTests: XCTestCase {
    func testSavedLoginSuccessSynchronizesWithoutSheet() async throws {
        let account = fixtureAccount()
        let service = FakeGradesService()
        service.savedResult = .success(())
        let model = GradesModel(service: service)
        bind(model, account)
        let task = Task { await model.start() }
        while service.syncContinuation == nil { await Task.yield() }
        XCTAssertNil(model.presentedAttempt)
        XCTAssertEqual(service.savedCount, 1)
        XCTAssertEqual(service.syncCount, 1)
        await model.sheetDismissed(id: UUID())
        XCTAssertEqual(service.syncCount, 1)
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await task.value
        XCTAssertNotNil(model.report)
    }

    func testSavedLoginChallengeUsesSameAttemptAndSyncsOnce() async throws {
        let account = fixtureAccount()
        let service = FakeGradesService()
        service.savedResult = .failure(.authRequired)
        let model = GradesModel(service: service)
        bind(model, account)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        XCTAssertEqual(id, service.lastAttemptID)
        XCTAssertEqual(service.savedCount, 1)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        await model.sheetDismissed(id: id)
        XCTAssertEqual(service.syncCount, 1)
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNotNil(model.report)
    }

    func testClearOrAccountChangeCancelsPendingSavedLogin() async {
        for changeAccount in [false, true] {
            let vault = FakeAccountVault()
            vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
            let account = SchoolAccountModel(vault: vault)
            account.restore()
            let service = FakeGradesService()
            service.delaySaved = true
            let model = GradesModel(service: service)
            bind(model, account)
            let task = Task { await model.start() }
            while service.savedContinuation == nil { await Task.yield() }
            if changeAccount {
                vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "fixture"), version: "v2")
                account.restore()
                model.observeAccountRevision(account.revision)
            } else { model.clear() }
            XCTAssertEqual(service.cancelCount, 1)
            service.savedContinuation?.resume(returning: .success(()))
            await task.value
            XCTAssertNil(model.report)
            XCTAssertNil(model.attempt)
            XCTAssertEqual(service.syncCount, 0)
        }
    }

    private func fixtureAccount() -> SchoolAccountModel {
        let vault = FakeAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        return account
    }

    private func bind(_ model: GradesModel, _ account: SchoolAccountModel) {
        model.bindAccountState({ (account.revision, account.isChanging) },
                               token: { account.authorizationToken() },
                               credential: { account.hasSavedAccount ? try account.credentialForLogin() : nil })
    }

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

    func testAccountRevisionClearsLateSyncAndStableRestoreRetainsReport() async throws {
        let vault = FakeAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        model.observeAccountRevision(account.revision)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        let revision = account.revision
        account.restore()
        XCTAssertEqual(account.revision, revision)
        model.observeAccountRevision(account.revision)
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNotNil(model.report)
        account.restore()
        model.observeAccountRevision(account.revision)
        XCTAssertNotNil(model.report)
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture2", password: "fixture2"), version: "v2")
        account.restore()
        model.observeAccountRevision(account.revision)
        XCTAssertNil(model.report)
        service.verifyContinuation = nil
        await model.start()
        let next = try XCTUnwrap(model.attempt?.id)
        let pending = Task { await model.complete(id: next, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        vault.failure = true
        account.restore()
        model.observeAccountRevision(account.revision)
        XCTAssertNil(model.attempt)
        service.verifyContinuation?.resume(returning: .success(()))
        await pending.value
        await model.sheetDismissed(id: next)
        XCTAssertNil(model.report)
        XCTAssertEqual(service.syncCount, 1)
    }

    func testAccountChangeDiscardsPendingReport() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        model.observeAccountRevision(10)
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        model.observeAccountRevision(11)
        XCTAssertNil(model.attempt)
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNil(model.report)
        XCTAssertFalse(model.busy)
    }

    func testTwoWindowsRejectLateResultsBeforeObservationCallback() async throws {
        let vault = FakeAccountVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let firstService = FakeGradesService(), secondService = FakeGradesService()
        let first = GradesModel(service: firstService), second = GradesModel(service: secondService)
        first.bindAccountState({ (account.revision, account.isChanging) })
        second.bindAccountState({ (account.revision, account.isChanging) })
        await first.start()
        await second.start()
        let firstID = try XCTUnwrap(first.attempt?.id)
        let secondID = try XCTUnwrap(second.attempt?.id)
        let firstVerify = Task { await first.complete(id: firstID, landing: "fixture", cookies: []) }
        while firstService.verifyContinuation == nil { await Task.yield() }
        firstService.verifyContinuation?.resume(returning: .success(()))
        await firstVerify.value
        let firstSync = Task { await first.sheetDismissed(id: firstID) }
        while firstService.syncContinuation == nil { await Task.yield() }
        let secondVerify = Task { await second.complete(id: secondID, landing: "fixture", cookies: []) }
        while secondService.verifyContinuation == nil { await Task.yield() }
        let originalRevision = account.revision
        account.restore()
        XCTAssertEqual(account.revision, originalRevision)
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture2", password: "fixture2"), version: "v2"
        )
        account.restore()
        XCTAssertNotEqual(account.revision, originalRevision)
        firstService.syncContinuation?.resume(returning: .success(fixtureReport()))
        secondService.verifyContinuation?.resume(returning: .success(()))
        await firstSync.value
        await secondVerify.value
        await second.sheetDismissed(id: secondID)
        XCTAssertNil(first.report)
        XCTAssertNil(second.report)
        XCTAssertNil(second.attempt)
        XCTAssertEqual(secondService.syncCount, 0)
    }

    func testChangingAccountBlocksBeginAndSync() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        let state = FakeAccountState()
        model.bindAccountState({ (state.revision, state.changing) })
        state.changing = true
        await model.start()
        XCTAssertNil(model.attempt)
        state.changing = false
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        state.changing = true
        await model.sheetDismissed(id: id)
        XCTAssertEqual(service.syncCount, 0)
        XCTAssertNil(model.report)
    }

    func testTwoWindowPresentationReadsHideOnAccountChangeBeforeCallbacks() async throws {
        let state = FakeAccountState()
        let firstService = FakeGradesService(), secondService = FakeGradesService()
        let first = GradesModel(service: firstService), second = GradesModel(service: secondService)
        first.bindAccountState({ (state.revision, state.changing) })
        second.bindAccountState({ (state.revision, state.changing) })
        await first.start()
        await second.start()
        let firstID = try XCTUnwrap(first.presentedAttempt?.id)
        let verify = Task { await first.complete(id: firstID, landing: "fixture", cookies: []) }
        while firstService.verifyContinuation == nil { await Task.yield() }
        firstService.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await first.sheetDismissed(id: firstID) }
        while firstService.syncContinuation == nil { await Task.yield() }
        firstService.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNotNil(first.presentedReport)
        XCTAssertNotNil(second.presentedAttempt)
        state.changing = true
        XCTAssertNil(first.presentedReport)
        XCTAssertNil(second.presentedAttempt)
        state.changing = false
        XCTAssertNotNil(first.presentedReport)
        XCTAssertNotNil(second.presentedAttempt)
        state.revision += 1
        XCTAssertNil(first.presentedReport)
        XCTAssertNil(second.presentedAttempt)
        // Pure reads do not clear state or end the held attempt.
        XCTAssertNotNil(first.report)
        XCTAssertNotNil(second.attempt)
        XCTAssertEqual(secondService.endCount, 0)
        first.observeAccountRevision(state.revision)
        second.observeAccountRevision(state.revision)
        XCTAssertNil(first.report)
        XCTAssertNil(second.attempt)
    }

    func testSyncGuardInvalidatesImmediatelyOnAccountChange() async throws {
        let vault = FakeAccountVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: "v1"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        model.bindAccountState({ (account.revision, account.isChanging) },
                               token: { account.authorizationToken() })
        await model.start()
        let id = try XCTUnwrap(model.attempt?.id)
        let verify = Task { await model.complete(id: id, landing: "fixture", cookies: []) }
        while service.verifyContinuation == nil { await Task.yield() }
        service.verifyContinuation?.resume(returning: .success(()))
        await verify.value
        let sync = Task { await model.sheetDismissed(id: id) }
        while service.syncContinuation == nil { await Task.yield() }
        let guardCheck = try XCTUnwrap(service.syncGuard)
        XCTAssertTrue(guardCheck())
        account.restore()
        XCTAssertTrue(guardCheck())
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture2", password: "fixture2"), version: "v2"
        )
        account.restore()
        // No view callback or model operation is needed to invalidate the KMP guard.
        XCTAssertFalse(guardCheck())
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNil(model.presentedReport)
    }

    func testClearInvalidatesOnlyItsOwnAttemptGuard() async throws {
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
        let guardCheck = try XCTUnwrap(service.syncGuard)
        XCTAssertTrue(guardCheck())
        model.clear()
        XCTAssertFalse(guardCheck())
        service.syncContinuation?.resume(returning: .success(fixtureReport()))
        await sync.value
        XCTAssertNil(model.report)
    }

    func testRebindingInvalidatedTokenAllowsNextAuthorization() async throws {
        let service = FakeGradesService()
        let model = GradesModel(service: service)
        var token = SchoolAccountAuthorizationToken()

        model.bindAccountState({ (1, false) }, token: { token })
        await model.start()
        let original = try XCTUnwrap(model.presentedAttempt)
        token.invalidate()
        token = SchoolAccountAuthorizationToken()
        XCTAssertNil(model.presentedAttempt)

        model.bindAccountState({ (1, false) }, token: { token })
        await model.start()
        let replacement = try XCTUnwrap(model.presentedAttempt)
        XCTAssertNotEqual(replacement.id, original.id)
        XCTAssertEqual(service.cancelCount, 1)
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
    var syncGuard: (@Sendable () -> Bool)?
    var syncCount = 0
    var endCount = 0
    var cancelCount = 0
    var savedCount = 0
    var delaySaved = false
    var savedResult: Result<Void, PocketIssue>?
    var savedContinuation: CheckedContinuation<Result<Void, PocketIssue>, Never>?
    var lastAttemptID: UUID?
    func begin() async -> Result<GradesAttempt, PocketIssue> {
        if delayBegin { return await withCheckedContinuation { beginContinuation = $0 } }
        return .success(makeAttempt())
    }
    func makeAttempt() -> GradesAttempt {
        let web = SchoolLogin(url: URL(string: "https://fixture.invalid")!, allowsNavigation: { _ in false },
                              isLandingPage: { _ in false }, complete: { _, _ in .failure(.unexpected) }, cancel: {})
        var attempt = GradesAttempt(web: web, verify: { _, _ in
            await withCheckedContinuation { self.verifyContinuation = $0 }
        }, sync: { isCurrent in
            self.syncGuard = isCurrent
            self.syncCount += 1
            return await withCheckedContinuation { self.syncContinuation = $0 }
        }, end: { self.endCount += 1 })
        attempt.cancelRequests = { self.cancelCount += 1 }
        if delaySaved || savedResult != nil {
            attempt.saved = { _, _ in
                self.savedCount += 1
                if self.delaySaved { return await withCheckedContinuation { self.savedContinuation = $0 } }
                return self.savedResult ?? .failure(.unexpected)
            }
        }
        lastAttemptID = attempt.id
        return attempt
    }
}

@MainActor
private final class FakeAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    var failure = false
    func read() throws -> SchoolAccountRecord? { if failure { throw SchoolAccountError.unavailable }; return record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor private final class FakeAccountState {
    var revision = 1
    var changing = false
}
