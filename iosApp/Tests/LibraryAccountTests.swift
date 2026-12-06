import XCTest
@testable import UPCPocket

@MainActor final class LibraryAccountTests: XCTestCase {
    func testRevokedScopePreventsRequestsBeforeTransport() async throws {
        let transport = AccountTransport()
        let owner = SchoolAccountAuthorizationToken()
        let page = SchoolAccountAuthorizationToken()
        let repo = LibraryRepository(transport: transport.send).scoped(account: owner, page: page)
        _ = try await repo.filters("seat")
        page.invalidate()
        do { _ = try await repo.filters("seat"); XCTFail("退出后不得请求") }
        catch { XCTAssertTrue(error is CancellationError) }
        do { try await repo.cancel("seat", reservation: "1"); XCTFail("退出后不得取消预约") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(transport.paths, ["/rest/v2/free/filters"])
    }

    func testExchangeRequiresExplicitSuccessBeforeUser() async throws {
        let transport = AccountTransport()
        transport.unknownExchange = true
        let repo = LibraryRepository(transport: transport.send)
        do { _ = try await repo.authenticate("app", alreadySeatToken: false); XCTFail() } catch { }
        XCTAssertEqual(transport.paths, ["/rest/ssoAuth"])
        transport.paths = []
        transport.unknownExchange = false
        let session = try await repo.authenticate("app", alreadySeatToken: false)
        XCTAssertEqual(session.user.username, "fixture")
        XCTAssertEqual(transport.paths, ["/rest/ssoAuth", "/rest/v2/user"])
    }

    func testRevokedGateRejectsReadBeforeStarting() async {
        let token = SchoolAccountAuthorizationToken()
        token.invalidate()
        var entered = false
        do {
            _ = try await token.authorizedRead { entered = true; return 1 }
            XCTFail("失效令牌不应启动请求")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(entered)
    }

    func testRevocationCancelsRegisteredReadAndDiscardsLateValue() async {
        let token = SchoolAccountAuthorizationToken()
        let state = ReadCancellationState()
        let task = Task { @MainActor in
            try await token.authorizedRead {
                state.entered = true
                do { try await Task.sleep(for: .seconds(60)) }
                catch { state.cancelled = true }
                return 1 // Simulates a transport that returns despite cancellation.
            }
        }
        while !state.entered { await Task.yield() }
        token.invalidate()
        do { _ = try await task.value; XCTFail("撤销后不得接纳迟到结果") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(state.cancelled)
    }

    func testParentCancellationPropagatesToRegisteredRead() async {
        let token = SchoolAccountAuthorizationToken()
        let state = ReadCancellationState()
        let task = Task { @MainActor in
            try await token.authorizedRead {
                state.entered = true
                do { try await Task.sleep(for: .seconds(60)) }
                catch { state.cancelled = true; throw error }
                return 1
            }
        }
        while !state.entered { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; XCTFail("取消后不得接纳结果") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(state.cancelled)
    }

    func testSavedLoginReadsOnlyMatchingIdentityAndEmptyRooms() async {
        let login = LibraryLoginFixture(), repository = AccountTransport()
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: account())
        await settle(model)
        XCTAssertEqual(login.count, 1)
        XCTAssertNil(model.webAttempt)
        XCTAssertTrue(model.isAuthorized)
        await model.loadFilters()
        XCTAssertEqual(model.rooms?.count, 0)
        XCTAssertEqual(repository.paths, ["/rest/ssoAuth", "/rest/v2/user", "/rest/v2/free/filters", "/rest/v2/room/stats2/1/2025-09-01"])
    }

    func testChallengeUsesWebAndWrongIdentityNeverReads() async throws {
        let login = LibraryLoginFixture(), repository = AccountTransport()
        login.result = .failure(.authRequired)
        repository.username = "other"
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: account())
        await settle(model)
        XCTAssertNotNil(model.webAttempt)
        let attempt = try XCTUnwrap(model.webAttempt)
        model.acceptWeb("synthetic", alreadySeatToken: false, attempt: attempt)
        await settle(model)
        XCTAssertFalse(model.isAuthorized)
        XCTAssertEqual(repository.paths, ["/rest/ssoAuth", "/rest/v2/user"])
        XCTAssertNotNil(model.error)
    }

    func testOldWebCallbacksCannotCrossSameAccountAttemptsOrReload() async throws {
        let login = LibraryLoginFixture(), repository = AccountTransport()
        login.result = .failure(.authRequired)
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        let account = account()
        model.start(account: account)
        await settle(model)
        let old = try XCTUnwrap(model.webAttempt)
        model.clear()
        model.start(account: account)
        await settle(model)
        let current = try XCTUnwrap(model.webAttempt)
        model.acceptWeb("stale", alreadySeatToken: false, attempt: old)
        model.webFailed("旧错误", attempt: old)
        XCTAssertTrue(repository.paths.isEmpty)
        XCTAssertNil(model.webError)
        model.reloadWeb(attempt: current)
        let reloaded = try XCTUnwrap(model.webAttempt)
        model.acceptWeb("stale", alreadySeatToken: false, attempt: current)
        XCTAssertTrue(repository.paths.isEmpty)
        model.acceptWeb("current", alreadySeatToken: false, attempt: reloaded)
        await settle(model)
        XCTAssertTrue(model.isAuthorized)
    }

    func testWhitespaceIsTrimmedButCaseAndLeadingZerosRemainSignificant() async {
        for (name, matches) in [(" fixture ", true), ("Fixture", false), ("0fixture", false)] {
            let login = LibraryLoginFixture(), repository = AccountTransport()
            repository.username = name
            let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
            model.start(account: account())
            await settle(model)
            XCTAssertEqual(model.isAuthorized, matches)
            await model.loadFilters()
            XCTAssertEqual(repository.paths.contains("/rest/v2/free/filters"), matches)
        }
    }

    func testOldWebCallbacksCannotCrossAccountAToBToA() async throws {
        let vault = LibraryAccountFixtureVault()
        // Use a single mutable vault so each restored identity has a new generation.
        let changing = SchoolAccountModel(vault: vault)
        changing.restore()
        let login = LibraryLoginFixture(), repository = AccountTransport()
        login.result = .failure(.authRequired)
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: changing); await settle(model)
        let oldA = try XCTUnwrap(model.webAttempt)
        model.clear(); vault.username = "other"; vault.version = "v2"; changing.restore()
        model.start(account: changing); await settle(model)
        let oldB = try XCTUnwrap(model.webAttempt)
        model.clear(); vault.username = "fixture"; vault.version = "v3"; changing.restore()
        model.start(account: changing); await settle(model)
        XCTAssertNotNil(model.webAttempt)
        model.acceptWeb("old-a", alreadySeatToken: false, attempt: oldA)
        model.acceptWeb("old-b", alreadySeatToken: false, attempt: oldB)
        model.webFailed("旧错误", attempt: oldA)
        XCTAssertTrue(repository.paths.isEmpty)
        XCTAssertNil(model.webError)
        model.clear()
    }

    func testClearCancelsLateAuthenticationBeforeReads() async {
        let login = LibraryLoginFixture(), repository = AccountTransport()
        repository.delay = true
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: account())
        while repository.continuation == nil { await Task.yield() }
        model.clear()
        XCTAssertEqual(login.cancelCount, 1)
        repository.continuation?.resume()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.rooms)
        XCTAssertEqual(repository.paths, ["/rest/ssoAuth", "/rest/v2/user"])
    }

    func testExpiredSessionWithdrawsReadResults() async {
        let login = LibraryLoginFixture(), repository = AccountTransport()
        repository.roomsError = .signInRequired
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: account())
        await settle(model)
        await model.loadFilters()
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.filters)
        XCTAssertNotNil(model.error)
    }

    func testChangedAccountRejectsLateIdentityAndMakesNoRead() async {
        let vault = LibraryAccountFixtureVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let login = LibraryLoginFixture(), repository = AccountTransport()
        repository.delay = true
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: login)
        model.start(account: account)
        while repository.continuation == nil { await Task.yield() }
        vault.version = "v2"
        account.restore()
        repository.continuation?.resume()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.rooms)
        XCTAssertEqual(repository.paths, ["/rest/ssoAuth", "/rest/v2/user"])
        model.clear()
    }

    func testFailedFilterRefreshKeepsItsErrorAndDoesNotReloadOldRooms() async {
        let repository = AccountTransport()
        let model = LibraryModel(repository: LibraryRepository(transport: repository.send), loginService: LibraryLoginFixture())
        model.start(account: account())
        await settle(model)
        await model.loadFilters()
        XCTAssertEqual(model.rooms?.count, 0)

        repository.filtersError = .unavailable
        await model.loadFilters()
        XCTAssertEqual(model.error, LibraryIssue.unavailable.localizedDescription)
        XCTAssertEqual(model.rooms?.count, 0)
        XCTAssertEqual(repository.paths.filter { $0.contains("/room/stats2/") }.count, 1)
    }

    private func account() -> SchoolAccountModel {
        let vault = LibraryAccountFixtureVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        return account
    }
    private func settle(_ model: LibraryModel) async {
        while model.isSigningIn { await Task.yield() }
    }
}

@MainActor private final class AccountTransport {
    var paths: [String] = []
    var unknownExchange = false
    var username = "fixture"
    var delay = false
    var continuation: CheckedContinuation<Void, Never>?
    var filtersError: LibraryIssue?
    var roomsError: LibraryIssue?
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        paths.append(url.path)
        let data: Any
        switch url.path {
        case "/rest/ssoAuth": data = ["token": "seat"]
        case "/rest/v2/user":
            if delay { await withCheckedContinuation { continuation = $0 } }
            data = ["id": "id", "username": username, "name": "fixture"]
        case "/rest/v2/free/filters":
            if let filtersError { throw filtersError }
            data = ["dates": ["2025-09-01"], "buildings": [["1", "fixture"]]]
        case "/rest/v2/room/stats2/1/2025-09-01":
            if let roomsError { throw roomsError }
            data = [] as [String]
        default: throw LibraryIssue.invalidResponse
        }
        let body: [String: Any] = unknownExchange && url.path == "/rest/ssoAuth"
            ? ["data": data] : ["status": "success", "data": data]
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (try JSONSerialization.data(withJSONObject: body), response)
    }
}

@MainActor private final class ReadCancellationState {
    var entered = false
    var cancelled = false
}

@MainActor final class LibraryAccountFixtureVault: SchoolAccountVault {
    var version = "v1"
    var username = "fixture"
    func read() throws -> SchoolAccountRecord? {
        SchoolAccountRecord(credential: SchoolAccountCredential(username: username, password: "fixture"), version: version)
    }
    func write(_ record: SchoolAccountRecord) throws { }
    func delete() throws { }
}

@MainActor final class LibraryLoginFixture: LibraryLoginService {
    var count = 0
    var cancelCount = 0
    var result: Result<String, PocketIssue> = .success("synthetic")
    func begin() async -> Result<LibraryLogin, PocketIssue> {
        .success(LibraryLogin(complete: { _, _ in self.count += 1; return self.result },
                                  cancel: { self.cancelCount += 1 }, end: {}))
    }
}
