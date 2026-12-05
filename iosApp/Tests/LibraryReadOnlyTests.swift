import XCTest
@testable import UPCPocket

@MainActor final class LibraryReadOnlyTests: XCTestCase {
    func testLateCancelledFiltersCannotOverwriteNewAttemptScope() async throws {
        let transport = DelayedScopeTransport()
        let accountA = SchoolAccountAuthorizationToken(), accountB = SchoolAccountAuthorizationToken()
        let factory = LibraryReadRepository(transport: transport.send)
        let first = factory.newAttempt(authorization: accountA)
        let second = factory.newAttempt(authorization: accountB)
        let pending = Task { @MainActor in try await first.filters("seatA") }
        while transport.firstFilters == nil { await Task.yield() }
        first.invalidate()
        accountA.invalidate()
        pending.cancel()
        _ = try await second.filters("seatB")
        transport.firstFilters?.resume()
        _ = try? await pending.value
        let before = transport.paths.count
        do { _ = try await first.rooms("seatA", building: "1", date: "2025-09-01"); XCTFail("旧 scope 应已失效") } catch { }
        do { _ = try await first.filters("seatA"); XCTFail("旧 scope 不得重新填充") } catch { }
        XCTAssertEqual(transport.paths.count, before)
        let rooms = try await second.rooms("seatB", building: "2", date: "2025-09-02")
        XCTAssertEqual(rooms.map(\.id), ["4"])
        second.invalidate()
        let after = transport.paths.count
        do { _ = try await second.rooms("seatB", building: "2", date: "2025-09-02"); XCTFail("退出后不得读取") } catch { }
        XCTAssertEqual(transport.paths.count, after)
    }

    func testReadOnlyRepositoryRejectsOtherEndpointsBeforeTransport() async throws {
        let transport = ReadTransportProbe()
        let repo = LibraryRepository(enabled: true, transport: transport.send, readOnly: true)
        let room = LibraryRoom(id: "4", name: "room", floor: nil)
        let seat = LibrarySeat(id: "11", name: "seat", row: 0, column: 0, enabled: true, campusOnly: false, status: "FREE")
        let booking = LibraryBooking(room: room, date: "2025-09-01", seat: seat,
                                     start: LibraryTime(id: "480", label: "08:00"), end: LibraryTime(id: "600", label: "10:00"))
        let session = LibrarySession(user: LibraryUser(id: "id", username: "fixture", name: "fixture"), token: "seat")
        do { try await repo.cancel("seat", reservation: "1"); XCTFail() } catch { }
        do { try await repo.reserve(session, booking: booking); XCTFail() } catch { }
        do { _ = try await repo.layout("seat", room: "4", date: "2025-09-01"); XCTFail() } catch { }
        do { _ = try await repo.history("seat", page: 1); XCTFail() } catch { }
        do { _ = try await repo.rooms("seat", building: "1", date: "2025-09-01"); XCTFail() } catch { }
        XCTAssertTrue(transport.paths.isEmpty)
        _ = try await repo.filters("seat")
        do { _ = try await repo.rooms("seat", building: "2", date: "2025-09-01"); XCTFail() } catch { }
        do { _ = try await repo.rooms("other", building: "1", date: "2025-09-01"); XCTFail() } catch { }
        _ = try await repo.rooms("seat", building: "1", date: "2025-09-01")
        XCTAssertEqual(transport.paths, ["/rest/v2/free/filters", "/rest/v2/room/stats2/1/2025-09-01"])
    }

    func testReadOnlyExchangeRequiresExplicitSuccessBeforeUser() async throws {
        let transport = ReadTransportProbe()
        transport.unknownExchange = true
        let repo = LibraryRepository(enabled: true, transport: transport.send, readOnly: true)
        do { _ = try await repo.authenticateReadOnly("app", alreadySeatToken: false, isCurrent: { true }); XCTFail() } catch { }
        XCTAssertEqual(transport.paths, ["/rest/ssoAuth"])
        transport.paths = []
        transport.unknownExchange = false
        let session = try await repo.authenticateReadOnly("app", alreadySeatToken: false, isCurrent: { true })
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
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
        model.start(account: account())
        await settle(model)
        XCTAssertEqual(login.count, 1)
        XCTAssertFalse(model.showWeb)
        XCTAssertTrue(model.isAuthorized)
        XCTAssertEqual(model.visibleRooms?.count, 0)
        XCTAssertEqual(repository.requests, ["authenticate", "filters", "rooms"])
    }

    func testChallengeUsesWebAndWrongIdentityNeverReads() async throws {
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        login.result = .failure(.authRequired)
        repository.username = "other"
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
        model.start(account: account())
        await settle(model)
        XCTAssertTrue(model.showWeb)
        let attempt = try XCTUnwrap(model.webAttempt)
        model.acceptWeb("synthetic", alreadySeatToken: false, attempt: attempt)
        await settle(model)
        XCTAssertFalse(model.isAuthorized)
        XCTAssertEqual(repository.requests, ["authenticate"])
        XCTAssertNotNil(model.error)
    }

    func testOldWebCallbacksCannotCrossSameAccountAttemptsOrReload() async throws {
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        login.result = .failure(.authRequired)
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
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
        XCTAssertTrue(repository.requests.isEmpty)
        XCTAssertNil(model.webError)
        model.reloadWeb(attempt: current)
        let reloaded = try XCTUnwrap(model.webAttempt)
        model.acceptWeb("stale", alreadySeatToken: false, attempt: current)
        XCTAssertTrue(repository.requests.isEmpty)
        model.acceptWeb("current", alreadySeatToken: false, attempt: reloaded)
        await settle(model)
        XCTAssertTrue(model.isAuthorized)
    }

    func testWhitespaceIsTrimmedButCaseAndLeadingZerosRemainSignificant() async {
        for (name, matches) in [(" fixture ", true), ("Fixture", false), ("0fixture", false)] {
            let login = ReadLoginFake(), repository = ReadRepositoryFake()
            repository.username = name
            let model = LibraryReadOnlyModel(loginService: login, repository: repository)
            model.start(account: account())
            await settle(model)
            XCTAssertEqual(model.isAuthorized, matches)
            XCTAssertEqual(repository.requests.contains("filters"), matches)
        }
    }

    func testOldWebCallbacksCannotCrossAccountAToBToA() async throws {
        let vault = ReadAccountVault()
        // Use a single mutable vault so each restored identity has a new generation.
        let changing = SchoolAccountModel(vault: vault)
        changing.restore()
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        login.result = .failure(.authRequired)
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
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
        XCTAssertTrue(repository.requests.isEmpty)
        XCTAssertNil(model.webError)
        model.clear()
    }

    func testClearCancelsLateAuthenticationBeforeReads() async {
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        repository.delay = true
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
        model.start(account: account())
        while repository.continuation == nil { await Task.yield() }
        model.clear()
        XCTAssertEqual(login.cancelCount, 1)
        repository.continuation?.resume()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.visibleRooms)
        XCTAssertEqual(repository.requests, ["authenticate"])
    }

    func testExpiredSessionWithdrawsReadResults() async {
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        repository.roomsError = .signInRequired
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
        model.start(account: account())
        await settle(model)
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.visibleFilters)
        XCTAssertNotNil(model.error)
    }

    func testChangedAccountRejectsLateIdentityAndMakesNoRead() async {
        let vault = ReadAccountVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let login = ReadLoginFake(), repository = ReadRepositoryFake()
        repository.delay = true
        let model = LibraryReadOnlyModel(loginService: login, repository: repository)
        model.start(account: account)
        while repository.continuation == nil { await Task.yield() }
        vault.version = "v2"
        account.restore()
        repository.continuation?.resume()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(model.isAuthorized)
        XCTAssertNil(model.visibleRooms)
        XCTAssertEqual(repository.requests, ["authenticate"])
        model.clear()
    }

    private func account() -> SchoolAccountModel {
        let vault = ReadAccountVault()
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        return account
    }
    private func settle(_ model: LibraryReadOnlyModel) async {
        while model.busy { await Task.yield() }
    }
}

@MainActor private final class DelayedScopeTransport {
    var firstFilters: CheckedContinuation<Void, Never>?
    var paths: [String] = []
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
        paths.append("\(token):\(url.path)")
        let data: Any
        if url.path == "/rest/v2/free/filters" {
            if token == "seatA" { await withCheckedContinuation { firstFilters = $0 } }
            data = token == "seatA"
                ? ["dates": ["2025-09-01"], "buildings": [["1", "A"]]]
                : ["dates": ["2025-09-02"], "buildings": [["2", "B"]]]
        } else if token == "seatB" && url.path == "/rest/v2/room/stats2/2/2025-09-02" {
            data = [["roomId": "4", "room": "B room"]]
        } else { throw LibraryIssue.invalidResponse }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (try JSONSerialization.data(withJSONObject: ["status": "success", "data": data]), response)
    }
}

@MainActor private final class ReadTransportProbe {
    var paths: [String] = []
    var unknownExchange = false
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        paths.append(url.path)
        let data: Any
        switch url.path {
        case "/rest/ssoAuth": data = ["token": "seat"]
        case "/rest/v2/user": data = ["id": "id", "username": "fixture", "name": "fixture"]
        case "/rest/v2/free/filters": data = ["dates": ["2025-09-01"], "buildings": [["1", "fixture"]]]
        case "/rest/v2/room/stats2/1/2025-09-01": data = [] as [String]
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

@MainActor private final class ReadAccountVault: SchoolAccountVault {
    var version = "v1"
    var username = "fixture"
    func read() throws -> SchoolAccountRecord? {
        SchoolAccountRecord(credential: SchoolAccountCredential(username: username, password: "fixture"), version: version)
    }
    func write(_ record: SchoolAccountRecord) throws { }
    func delete() throws { }
}

@MainActor private final class ReadLoginFake: LibraryReadLoginService {
    var count = 0
    var cancelCount = 0
    var result: Result<String, PocketIssue> = .success("synthetic")
    func begin() async -> Result<LibraryReadLogin, PocketIssue> {
        .success(LibraryReadLogin(complete: { _, _ in self.count += 1; return self.result },
                                  cancel: { self.cancelCount += 1 }, end: {}))
    }
}

@MainActor private final class ReadRepositoryFake: LibraryReadServing {
    var username = "fixture"
    var requests: [String] = []
    var delay = false
    var continuation: CheckedContinuation<Void, Never>?
    var roomsError: LibraryIssue?
    func authenticate(_ token: String, alreadySeatToken: Bool, isCurrent: () -> Bool) async throws -> LibrarySession {
        requests.append("authenticate")
        if delay { await withCheckedContinuation { continuation = $0 } }
        guard isCurrent() else { throw LibraryIssue.selectionChanged }
        return LibrarySession(user: LibraryUser(id: "fixture", username: username, name: "fixture"), token: "synthetic")
    }
    func filters(_ token: String) async throws -> LibraryFilters {
        requests.append("filters")
        return LibraryFilters(dates: ["2025-09-01"], buildings: [LibraryBuilding(id: "1", name: "fixture")])
    }
    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom] {
        requests.append("rooms")
        if let roomsError { throw roomsError }
        return []
    }
}
