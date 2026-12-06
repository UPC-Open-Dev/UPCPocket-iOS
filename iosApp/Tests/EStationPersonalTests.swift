import XCTest
@testable import UPCPocket

@MainActor final class EStationPersonalTests: XCTestCase {
    func testSavedAccountReadsPersonalPageWithoutOpeningWeb() async {
        let vault = PersonalAccountVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture", password: "synthetic"),
            version: "fixture"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakePersonalService()
        service.savedResult = .success(())
        let model = EStationPersonalModel(account: account, service: service)

        await model.begin()

        XCTAssertEqual(service.savedCount, 1)
        XCTAssertNil(model.webLogin)
        XCTAssertEqual(model.phase, .authorized)
        XCTAssertEqual(service.pageCount, 1)
        XCTAssertNotNil(model.presentedPage)
    }

    func testSavedAccountFallsBackToSameWebAttemptOnChallenge() async {
        let vault = PersonalAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "synthetic", password: "synthetic"), version: "fixture")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakePersonalService()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        XCTAssertEqual(service.savedCount, 1)
        let web = model.webLogin
        XCTAssertNotNil(web)
        await model.complete(webID: web!.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(service.completeCount, 1)
        XCTAssertEqual(model.phase, .authorized)
        model.invalidate()
        XCTAssertEqual(service.cancelCount, 1)
    }

    func testRequiresLoginAndDistinguishesEmptyFromFailure() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.load(.pending, page: 1)
        XCTAssertEqual(service.pageCount, 0)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(model.presentedPage?.total, 0)
        XCTAssertNil(model.issue)
        service.result = .failure(.invalidResponse)
        await model.load(.applications, page: 1)
        XCTAssertNil(model.presentedPage)
        XCTAssertEqual(model.issue, .invalidResponse)
        service.result = .failure(.authRequired)
        await model.load(.applications, page: 1)
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertNil(model.presentedPage)
        XCTAssertEqual(model.issue, .authRequired)
    }

    func testLatePageAndAccountChangeRemoveResults() async {
        let service = FakePersonalService()
        let vault = PersonalAccountVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextPage = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(StationPersonalPage(items: [], page: 2, total: 1, hasMore: false, pageInRange: false, completeForPage: false))
        }
        let old = Task { await model.load(.pending, page: 2) }
        for await _ in entered.stream {}
        await model.load(.applications, page: 1)
        release.continuation.finish()
        await old.value
        XCTAssertEqual(model.section, .applications)
        XCTAssertEqual(model.presentedPage?.page, 1)
        XCTAssertEqual(service.overlapCount, 0)
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "synthetic", password: "synthetic"), version: UUID().uuidString)
        account.restore()
        XCTAssertFalse(model.canPresent)
        XCTAssertNil(model.presentedPage)
        XCTAssertNil(model.webLogin)
        model.accountChanged()
        XCTAssertNil(model.presentedPage)
        XCTAssertEqual(model.phase, .signedOut)
    }

    func testSingleFlightKeepsOnlyLatestRequestAndRetriesFailedPage() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextPage = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(StationPersonalPage(items: [], page: 2, total: 1, hasMore: false, pageInRange: false, completeForPage: false))
        }
        let old = Task { await model.load(.pending, page: 2) }
        for await _ in entered.stream {}
        await model.load(.applications, page: 3)
        await model.load(.pending, page: 4)
        service.result = .failure(.network)
        release.continuation.finish()
        await old.value
        XCTAssertEqual(service.overlapCount, 0)
        XCTAssertEqual(service.requests.suffix(2).map { $0.1 }, [2, 4])
        XCTAssertEqual(model.section, .pending)
        XCTAssertEqual(model.requestedPage, 4)
        XCTAssertEqual(model.presentedIssue, .network)
        service.result = .success(StationPersonalPage(items: [], page: 4, total: 0, hasMore: false, pageInRange: false, completeForPage: false))
        await model.load(model.section, page: model.requestedPage)
        XCTAssertEqual(model.presentedPage?.page, 4)
    }

    func testOldWebCallbacksCannotAffectNewLogin() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        let old = model.webLogin!.id
        model.cancel(webID: old)
        await model.begin()
        let current = model.webLogin!.id
        await model.complete(webID: old, landing: "https://example.test/landing", cookies: [])
        model.webFailed(webID: old, issue: .webConnection)
        model.cancel(webID: old)
        XCTAssertEqual(model.webLogin?.id, current)
        XCTAssertEqual(service.completeCount, 0)
        await model.complete(webID: current, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(service.completeCount, 1)
        XCTAssertEqual(model.phase, .authorized)
    }

    func testBusyAccountAttemptHidesExistingReportBeforeObservationDelivery() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertNotNil(model.presentedPage)
        let timetable = await busyTimetable()
        let revision = account.revision
        do { try await account.save(username: "synthetic", password: "synthetic", confirmation: "synthetic", timetable: timetable); XCTFail("Expected busy") } catch {}
        XCTAssertEqual(account.revision, revision)
        XCTAssertNil(model.presentedPage)
        let count = service.pageCount
        await model.load(.pending, page: 1)
        XCTAssertEqual(service.pageCount, count)
        model.accountChanged()
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(service.endCount, 1)
    }

    func testBusyAccountAttemptPermanentlyInvalidatesPersonalPageAndLateRead() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertNotNil(model.presentedPage)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextPage = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(StationPersonalPage(items: [], page: 2, total: 0, hasMore: false, pageInRange: true, completeForPage: true))
        }
        let pending = Task { await model.load(.pending, page: 2) }
        for await _ in entered.stream {}
        let timetable = await busyTimetable()
        let revision = account.revision
        let token = account.authorizationToken()
        do { try await account.save(username: "synthetic", password: "synthetic", confirmation: "synthetic", timetable: timetable); XCTFail("Expected busy") } catch {}
        XCTAssertEqual(account.revision, revision)
        XCTAssertEqual(token?.isValid(), false)
        XCTAssertFalse(token === account.authorizationToken())
        XCTAssertFalse(model.canPresent)
        XCTAssertNil(model.presentedPage)
        XCTAssertNil(model.webLogin)
        let count = service.pageCount
        await model.load(.applications, page: 1)
        XCTAssertEqual(service.pageCount, count)
        release.continuation.finish()
        await pending.value
        XCTAssertNil(model.presentedPage)
        model.accountChanged()
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(service.endCount, 1)
        XCTAssertEqual(model.phase, .signedOut)
    }

    func testBusyAccountAttemptHidesOldLoginWithoutObservationDelivery() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        let oldWebID = model.webLogin!.id
        let timetable = await busyTimetable()
        let revision = account.revision
        do { try await account.save(username: "synthetic", password: "synthetic", confirmation: "synthetic", timetable: timetable); XCTFail("Expected busy") } catch {}
        XCTAssertEqual(account.revision, revision)
        XCTAssertNil(model.webLogin)
        await model.complete(webID: oldWebID, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(service.completeCount, 0)
        model.accountChanged()
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(service.endCount, 1)
    }

    private func busyTimetable() async -> TimetableModel {
        let defaults = UserDefaults(suiteName: "EStationPersonal.\(UUID())")!
        let timetable = TimetableModel(service: BusyTimetableService(), defaults: defaults)
        await timetable.beginLogin()
        return timetable
    }

    func testFailedVerificationEndsAttemptWithoutReading() async {
        let service = FakePersonalService()
        service.loginResult = .failure(.authRequired)
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertEqual(model.issue, .authRequired)
        XCTAssertEqual(service.pageCount, 0)
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(service.endCount, 1)
    }

    func testClosedDuringPageReadDiscardsLateResult() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        await model.begin()
        await model.complete(webID: model.webLogin!.id, landing: "https://example.test/landing", cookies: [])
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.nextPage = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(StationPersonalPage(items: [], page: 2, total: 0, hasMore: false, pageInRange: true, completeForPage: true))
        }
        let read = Task { await model.load(.pending, page: 2) }
        for await _ in entered.stream {}
        model.invalidate()
        release.continuation.finish()
        await read.value
        XCTAssertNil(model.presentedPage)
        XCTAssertEqual(model.phase, .signedOut)
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(service.endCount, 1)
    }

    func testLateCancelledBeginDoesNotEndNewAttempt() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.beforeBegin = {
            entered.continuation.finish()
            for await _ in release.stream {}
        }
        let old = Task { await model.begin() }
        for await _ in entered.stream {}
        model.invalidate()
        await model.begin()
        let current = model.webLogin!.id
        release.continuation.finish()
        await old.value
        XCTAssertEqual(service.endCount, 1)
        XCTAssertEqual(model.webLogin?.id, current)
        await model.complete(webID: current, landing: "https://example.test/landing", cookies: [])
        XCTAssertEqual(model.phase, .authorized)
        XCTAssertEqual(model.presentedPage?.page, 1)
        XCTAssertEqual(service.pageCount, 1)
    }

    func testClosedDuringLoginEndsLateAttempt() async {
        let service = FakePersonalService()
        let account = SchoolAccountModel(vault: PersonalAccountVault())
        account.restore()
        let model = EStationPersonalModel(account: account, service: service)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.beforeBegin = {
            entered.continuation.finish()
            for await _ in release.stream {}
        }
        let pending = Task { await model.begin() }
        for await _ in entered.stream {}
        model.invalidate()
        release.continuation.finish()
        await pending.value
        XCTAssertEqual(service.endCount, 1)
        XCTAssertEqual(service.pageCount, 0)
        XCTAssertEqual(model.phase, .signedOut)
    }

    func testSelectSectionBeforeBeginLoadsRequestedSection() async {
        let vault = PersonalAccountVault()
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "fixture", password: "synthetic"),
            version: "fixture"
        )
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let service = FakePersonalService()
        service.savedResult = .success(())
        let model = EStationPersonalModel(account: account, service: service)
        model.selectSection(.applications)
        await model.begin()
        XCTAssertEqual(model.section, .applications)
        XCTAssertEqual(service.requests.last?.0, .applications)
        XCTAssertEqual(service.requests.last?.1, 1)
    }
}

@MainActor private final class PersonalAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor private final class FakePersonalService: StationPersonalService {
    var loginResult: Result<Void, PocketIssue> = .success(())
    var savedCount = 0
    var savedResult: Result<Void, PocketIssue> = .failure(.authRequired)
    var cancelCount = 0
    func saved(_ login: StationPersonalLogin, credential: SchoolAccountCredential, token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> {
        savedCount += 1
        return savedResult
    }
    func cancelRequests(_ login: StationPersonalLogin) { cancelCount += 1 }
    var pageCount = 0
    var completeCount = 0
    var overlapCount = 0
    var requests: [(StationPersonalSection, Int)] = []
    var reading: Set<UUID> = []
    var activeAttempts: Set<UUID> = []
    var endCount = 0
    var beforeBegin: (() async -> Void)?
    var nextPage: (() async -> Result<StationPersonalPage, PocketIssue>)?
    var result: Result<StationPersonalPage, PocketIssue> = .success(StationPersonalPage(items: [], page: 1, total: 0, hasMore: false, pageInRange: true, completeForPage: true))
    func begin() async -> Result<StationPersonalLogin, PocketIssue> {
        if let beforeBegin { self.beforeBegin = nil; await beforeBegin() }
        let web = SchoolLogin(url: URL(string: "https://example.test")!, allowsNavigation: { _ in true },
                              isLandingPage: { $0 == "https://example.test/landing" },
                              complete: { _, _ in .failure(.unexpected) }, cancel: {})
        let attempt = StationPersonalLogin(id: UUID(), web: web, handle: NSObject())
        activeAttempts.insert(attempt.id)
        return .success(attempt)
    }
    func complete(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie]) async -> Result<Void, PocketIssue> {
        completeCount += 1
        guard activeAttempts.contains(login.id) else { return .failure(.superseded) }
        return loginResult
    }
    func page(_ login: StationPersonalLogin, section: StationPersonalSection, number: Int) async -> Result<StationPersonalPage, PocketIssue> {
        pageCount += 1
        guard activeAttempts.contains(login.id) else { return .failure(.superseded) }
        requests.append((section, number))
        guard reading.insert(login.id).inserted else { overlapCount += 1; return .failure(.loginInProgress) }
        defer { reading.remove(login.id) }
        if let read = nextPage { nextPage = nil; return await read() }
        return result
    }
    func end(_ login: StationPersonalLogin) async { endCount += 1; activeAttempts.remove(login.id) }
}

@MainActor private final class BusyTimetableService: TimetableService {
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> { .failure(.cacheMissing) }
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        .success(SchoolLogin(url: URL(string: "https://example.test")!, allowsNavigation: { _ in true },
                             isLandingPage: { _ in false }, complete: { _, _ in .failure(.unexpected) }, cancel: {}))
    }
    func signOut() async -> Result<Void, PocketIssue> { .success(()) }
    func time(for period: Int) -> BellTime? { nil }
}
