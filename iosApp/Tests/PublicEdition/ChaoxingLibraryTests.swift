import CryptoKit
import XCTest
@testable import UPCPocket

@MainActor
private final class ChaoxingTestVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    init(username: String = "2207010101", version: String = "v1") {
        record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: username, password: "pw"),
            version: version
        )
    }
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

private final class FakeChaoxingClient: ChaoxingClient, @unchecked Sendable {
    var identityUser = ChaoxingUser(sno: "2207010101")
    var roomsPage = ChaoxingSeatRoomPage(rooms: [
        ChaoxingSeatRoom(id: 101, name: "一层-东区", floor: "东区", capacity: 3, usedCount: 1, startMinute: 480, endMinute: 1320)
    ], totalRow: 1, totalPage: 1)
    var roomDetails: [ChaoxingSeatRoomDetail] = []
    var usedSeatsSequence: [Set<String>] = []
    var usedTimesResult: [ChaoxingTimeInterval] = []
    var submitOutcome: ChaoxingReservationResult = .success(seatNum: "001", day: "2026-12-07")
    var submitError: Error?
    var submitCount = 0
    var roomsCallCount = 0
    var onIdentity: (@Sendable () async -> Void)?
    var onSeatRoomDetail: (@Sendable () async -> Void)?

    func identity(cookieHeader _: String) async throws -> ChaoxingUser {
        if let onIdentity { await onIdentity() }
        return identityUser
    }

    func seatRooms(kind _: ChaoxingSeatKind, cookieHeader _: String, date _: String) async throws -> ChaoxingSeatRoomPage {
        roomsCallCount += 1
        return roomsPage
    }

    func seatRoomDetail(kind _: ChaoxingSeatKind, cookieHeader _: String, roomId _: Int, date _: String) async throws -> ChaoxingSeatRoomDetail {
        if let onSeatRoomDetail { await onSeatRoomDetail() }
        if roomDetails.count > 1 {
            return roomDetails.removeFirst()
        }
        return roomDetails.first!
    }

    func usedSeatNums(kind _: ChaoxingSeatKind, cookieHeader _: String, roomId _: Int, startMinute _: Int, endMinute _: Int, date _: String) async throws -> Set<String> {
        if usedSeatsSequence.count > 1 {
            return usedSeatsSequence.removeFirst()
        }
        return usedSeatsSequence.first ?? []
    }

    func usedTimes(kind _: ChaoxingSeatKind, cookieHeader _: String, roomId _: Int, seatNum _: String, date _: String) async throws -> [ChaoxingTimeInterval] {
        usedTimesResult
    }

    func submitReservation(
        kind _: ChaoxingSeatKind,
        cookieHeader _: String,
        roomId _: Int,
        date _: String,
        startMinute _: Int,
        endMinute _: Int,
        seatNum _: String,
        beforePost: @Sendable () async -> Bool
    ) async throws -> ChaoxingReservationResult {
        guard await beforePost() else { return .rejected("aborted") }
        submitCount += 1
        if let submitError { throw submitError }
        return submitOutcome
    }
}

@MainActor
private final class FakeChaoxingLoginService: ChaoxingLoginService {
    var result: Result<String, PocketIssue> = .success("synthetic")
    func begin() async -> Result<ChaoxingLoginAttempt, PocketIssue> {
        .success(ChaoxingLoginAttempt(
            complete: { _, _ in self.result },
            cancel: {},
            end: {}
        ))
    }
}

@MainActor
final class ChaoxingLibraryTests: XCTestCase {
    private func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func makeDetail() -> ChaoxingSeatRoomDetail {
        ChaoxingSeatRoomDetail(
            roomId: 101,
            name: "一层-东区",
            capacity: 3,
            timeUnit: 60,
            startMinute: 480,
            endMinute: 1320,
            places: [
                ChaoxingSeatPlace(seatNum: "001", x: 0, y: 0, width: 40, height: 40, rotate: 0),
                ChaoxingSeatPlace(seatNum: "002", x: 60, y: 0, width: 40, height: 40, rotate: 0),
                ChaoxingSeatPlace(seatNum: "003", x: 120, y: 0, width: 40, height: 40, rotate: 0),
            ],
            disabledSeatNums: ["002"],
            seatRulesKnown: true,
            minDurationMinutes: 60,
            maxDurationMinutes: 240,
            closed: false
        )
    }

    func testPublicParsersAndLiveRequestsFailClosed() async {
        XCTAssertThrowsError(try ChaoxingProtocol.parseIdentity(html: "")) {
            XCTAssertEqual($0 as? PocketIssue, .closedSource)
        }
        XCTAssertThrowsError(try ChaoxingReservationProtocol.parseSelectPage(html: "")) {
            XCTAssertEqual($0 as? PocketIssue, .closedSource)
        }
        do {
            _ = try await LiveChaoxingRepository().identity(cookieHeader: "synthetic")
            XCTFail("Expected a closed-source error")
        } catch {
            XCTAssertEqual(error as? PocketIssue, .closedSource)
        }

        let url = URL(string: "https://example.invalid/")!
        XCTAssertFalse(ChaoxingLoginPolicy.isAllowedLoginURL(url))
        XCTAssertFalse(ChaoxingLoginPolicy.hasSessionCookie("synthetic"))
    }

    func testRotatedSeatHitTesting() {
        let rotated = ChaoxingSeatPlace(seatNum: "A1", x: 100, y: 100, width: 80, height: 40, rotate: 90)
        let bounds = ChaoxingSeatMapGeometry.bounds(for: [rotated])!
        XCTAssertEqual(bounds.width, 40, accuracy: 0.1)
        XCTAssertEqual(bounds.height, 80, accuracy: 0.1)
        let centerHit = ChaoxingSeatMapGeometry.hitTest(
            viewPoint: CGPoint(x: 150, y: 150),
            places: [rotated],
            bounds: bounds,
            viewportSize: CGSize(width: 300, height: 300),
            zoom: 1,
            pan: .zero
        )
        XCTAssertEqual(centerHit?.seatNum, "A1")
    }

    func testChaoxingModelRejectsMismatchedSnoAndLatchesUnknownSubmissionAcrossChanges() async {
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-07T00:00:00Z")! // 08:00 Asia/Shanghai
        let client = FakeChaoxingClient()
        client.identityUser = ChaoxingUser(sno: "9999999999")
        let login = FakeChaoxingLoginService()
        let vault = ChaoxingTestVault(username: "2207010101")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let model = ChaoxingModel(client: client, loginService: login, clock: { fixedNow })
        await model.signInWithSavedAccount(account: account)
        XCTAssertFalse(model.hasSession)
        XCTAssertNotNil(model.authIssue)

        client.identityUser = ChaoxingUser(sno: "2207010101")
        let detail = makeDetail()
        client.roomDetails = [detail, detail, detail]
        client.usedSeatsSequence = [[], [], []]
        client.usedTimesResult = [ChaoxingTimeInterval(startMinute: 720, endMinute: 780)]

        await model.signInWithSavedAccount(account: account)
        XCTAssertTrue(model.hasSession)
        await model.openRoom(client.roomsPage.rooms[0])
        model.selectSeat("001")
        await Task.yield()
        XCTAssertTrue(model.canConfirm())

        client.submitError = URLError(.timedOut)
        await model.reserveSelected()
        XCTAssertTrue(model.reservationUnknown)
        XCTAssertFalse(model.canConfirm())
        XCTAssertEqual(client.submitCount, 1)

        // Switching seats, changing mode, or closing/reopening the room must NOT clear the lock!
        model.selectSeat("003")
        XCTAssertTrue(model.reservationUnknown)
        XCTAssertFalse(model.canConfirm())
        await model.reserveSelected()
        XCTAssertEqual(client.submitCount, 1)

        model.closeRoom()
        await model.openRoom(client.roomsPage.rooms[0])
        model.selectSeat("003")
        XCTAssertTrue(model.reservationUnknown)
        XCTAssertFalse(model.canConfirm())
        await model.reserveSelected()
        XCTAssertEqual(client.submitCount, 1)

        // Only explicit verification confirmation (or sign-out / account change) clears the lock.
        model.confirmCheckedOfficialRecord()
        XCTAssertFalse(model.reservationUnknown)
        XCTAssertTrue(model.canConfirm())
    }

    func testStaleSavedLoginAndClosedWebLoginCannotActivateSession() async {
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-07T00:00:00Z")!
        let vault = ChaoxingTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        // 1. Saved login paused in identity check while account changes (with session == nil).
        let client = FakeChaoxingClient()
        let login = FakeChaoxingLoginService()
        let model = ChaoxingModel(client: client, loginService: login, clock: { fixedNow })
        model.handleAccountRevisionChange(account.revision)

        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        client.onIdentity = {
            entered.continuation.finish()
            for await _ in release.stream {}
        }

        let loginTask = Task { await model.signInWithSavedAccount(account: account) }
        for await _ in entered.stream {}

        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010102", password: "pw"),
            version: "v2"
        )
        account.restore()
        model.handleAccountRevisionChange(account.revision)
        release.continuation.finish()
        await loginTask.value

        XCTAssertFalse(model.hasSession)
        XCTAssertEqual(client.roomsCallCount, 0)

        let webIssue = await model.completeWebLogin(cookieHeader: "synthetic", account: account)
        XCTAssertEqual(webIssue, PocketIssue.closedSource.detail)
        XCTAssertFalse(model.hasSession)
        XCTAssertEqual(client.roomsCallCount, 0)
    }

    func testAccountInvalidationDuringPreflightAbortsSubmit() async {
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-07T00:00:00Z")!
        let vault = ChaoxingTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let client = FakeChaoxingClient()
        let detail = makeDetail()
        client.roomDetails = [detail, detail]
        client.usedSeatsSequence = [[], []]
        let model = ChaoxingModel(client: client, loginService: FakeChaoxingLoginService(), clock: { fixedNow })

        await model.signInWithSavedAccount(account: account)
        XCTAssertTrue(model.hasSession)
        await model.openRoom(client.roomsPage.rooms[0])
        model.selectSeat("001")
        await Task.yield()
        XCTAssertTrue(model.canConfirm())

        let preflightEntered = AsyncStream<Void>.makeStream()
        let preflightRelease = AsyncStream<Void>.makeStream()
        client.onSeatRoomDetail = {
            preflightEntered.continuation.finish()
            for await _ in preflightRelease.stream {}
        }

        let reserveTask = Task { await model.reserveSelected() }
        for await _ in preflightEntered.stream {}

        // Invalidate account token mid-preflight before submitReservation runs.
        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010999", password: "pw"),
            version: "v2"
        )
        account.restore()
        preflightRelease.continuation.finish()
        await reserveTask.value

        XCTAssertEqual(client.submitCount, 0)
        XCTAssertFalse(model.reservationUnknown)
    }

    func testVerifyGuardBlocksNativeConfirmAndPreflightPost() async {
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-07T00:00:00Z")!
        let vault = ChaoxingTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let normalDetail = ChaoxingSeatRoomDetail(
            roomId: 101, name: "一层-东区", capacity: 3, timeUnit: 60,
            startMinute: 480, endMinute: 1320,
            places: makeDetail().places, disabledSeatNums: ["002"],
            seatRulesKnown: true, minDurationMinutes: 60, maxDurationMinutes: 240,
            closed: false, guardKnown: true, needVerify: false, verifyReason: ""
        )
        let verifyDetail = ChaoxingSeatRoomDetail(
            roomId: 101, name: "一层-东区", capacity: 3, timeUnit: 60,
            startMinute: 480, endMinute: 1320,
            places: makeDetail().places, disabledSeatNums: ["002"],
            seatRulesKnown: true, minDurationMinutes: 60, maxDurationMinutes: 240,
            closed: false, guardKnown: true, needVerify: true, verifyReason: "安全验证（易盾）"
        )

        let client = FakeChaoxingClient()
        client.roomDetails = [verifyDetail]
        client.usedSeatsSequence = [[]]
        let model = ChaoxingModel(client: client, loginService: FakeChaoxingLoginService(), clock: { fixedNow })
        await model.signInWithSavedAccount(account: account)
        await model.openRoom(client.roomsPage.rooms[0])
        model.selectSeat("001")
        await Task.yield()
        XCTAssertFalse(model.canConfirm())
        await model.reserveSelected()
        XCTAssertEqual(client.submitCount, 0)

        client.roomDetails = [normalDetail, verifyDetail]
        client.usedSeatsSequence = [[], []]
        await model.openRoom(client.roomsPage.rooms[0])
        model.selectSeat("001")
        await Task.yield()
        XCTAssertTrue(model.canConfirm())

        await model.reserveSelected()
        XCTAssertEqual(client.submitCount, 0)
        XCTAssertEqual(model.detail?.guardKnown, true)
        XCTAssertEqual(model.detail?.needVerify, true)
        XCTAssertEqual(model.detail?.verifyReason, "安全验证（易盾）")
        XCTAssertFalse(model.reserving)
        XCTAssertFalse(model.canConfirm())
    }
}
