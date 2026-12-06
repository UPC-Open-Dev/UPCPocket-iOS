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
    var result: Result<String, PocketIssue> = .success("oa_uid=1; oa_deptid=2")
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

    func testProtocolParsesIdentityRoomsDetailFloatPlacesAndUsedTimes() throws {
        let html = #"""
        <script>
        var userLoginInfo = {"extra":{"nested":{"ok":true}},"userInfo":{"sno":"2207010101","name":"test"}};
        </script>
        """#
        XCTAssertEqual(try ChaoxingProtocol.parseIdentity(html: html).sno, "2207010101")

        let roomsJson = #"""
        {
          "success": true,
          "data": {
            "totalRow": 1,
            "totalPage": 1,
            "seatRoomList": [
              {
                "id": 42,
                "firstLevelName": "古镇口",
                "secondLevelName": "东区二层",
                "capacity": 80,
                "curUsedCount": 12,
                "seatSpecialTime": { "monStartTime": "07:30", "monEndTime": "22:30" }
              }
            ]
          }
        }
        """#
        let page = try ChaoxingProtocol.parseSeatRooms(body: roomsJson, kind: .seat, date: "2026-12-07")
        XCTAssertEqual(page.rooms.count, 1)
        XCTAssertEqual(page.rooms[0].name, "古镇口-东区二层")
        XCTAssertEqual(page.rooms[0].startMinute, 450)
        XCTAssertEqual(page.rooms[0].endMinute, 1350)

        let detailJson = #"""
        {
          "success": true,
          "data": {
            "seatConfig": {
              "timeUnit": 30,
              "minReserveDuration": 1.0,
              "reserveDuration": 4.0,
              "commonTimeConfig": { "monStartTime": "08:00", "monEndTime": "22:00" }
            },
            "seatRoom": {
              "id": 42,
              "firstLevelName": "东区二层",
              "capacity": 2,
              "isOpen": 0
            },
            "seatAttributes": [
              { "seatNum": "001", "isReserve": 1 },
              { "seatNum": "002", "isReserve": 0 }
            ]
          }
        }
        """#
        let detail = try ChaoxingProtocol.parseSeatRoomDetail(body: detailJson, date: "2026-12-07", expectedRoomId: 42)
        XCTAssertEqual(detail.timeUnit, 30)
        XCTAssertEqual(detail.minDurationMinutes, 60)
        XCTAssertEqual(detail.maxDurationMinutes, 240)
        XCTAssertEqual(detail.disabledSeatNums, ["002"])
        XCTAssertTrue(detail.seatRulesKnown)
        XCTAssertFalse(detail.closed)

        let placesJson = #"""
        {
          "success": true,
          "data": [
            { "seatNum": "001", "xleft": 166.5, "ytop": "200.25", "width": 75.0, "height": 50.0, "rotate": 630 },
            { "seatNum": "002", "xleft": 300.0, "ytop": 200.0, "width": 75.0, "height": 50.0, "rotate": -90 }
          ]
        }
        """#
        let places = try ChaoxingProtocol.parseSeatPlaces(body: placesJson)
        XCTAssertEqual(places.count, 2)
        XCTAssertEqual(places[0].x, 166.5, accuracy: 0.001)
        XCTAssertEqual(places[0].y, 200.25, accuracy: 0.001)
        XCTAssertEqual(places[0].rotate, 270, accuracy: 0.001)
        XCTAssertEqual(places[1].rotate, 270, accuracy: 0.001)

        // Beijing 2026-12-07 08:00 -> 1765065600000 ms, 10:00 -> 1765072800000 ms
        let timesJson = #"{"success":true,"data":[[1765065600000, 1765072800000]]}"#
        let times = try ChaoxingProtocol.parseUsedTimes(body: timesJson)
        XCTAssertEqual(times, [ChaoxingTimeInterval(startMinute: 480, endMinute: 600)])
    }

    func testReservationProtocolEncAndStrictSubmitEnvelope() throws {
        let html = #"<input type="hidden" id="submit_enc" value="sec123"><script>var wfwEngineEnc='wfw456'; var riskCheckOpen=false;</script>"#
        let secrets = try ChaoxingReservationProtocol.parseSelectPage(html: html)
        XCTAssertEqual(secrets.submitEnc, "sec123")
        XCTAssertEqual(secrets.wfwEngineEnc, "wfw456")
        XCTAssertFalse(secrets.riskCheckRequired)

        let seatEnc = ChaoxingReservationProtocol.enc(
            kind: .seat, deptIdEnc: "d1", roomId: 101, day: "2026-12-07",
            startTime: "08:00", endTime: "10:00", seatNum: "015",
            submitEnc: "sec123", wfwEngineEnc: ""
        )
        XCTAssertEqual(seatEnc, md5("[deptIdEnc=d1][roomId=101][day=2026-12-07][startTime=08:00][endTime=10:00][seatNum=015][captcha=][wyToken=][sec123]"))

        let engineEnc = ChaoxingReservationProtocol.enc(
            kind: .seatengine, deptIdEnc: "d1", roomId: 202, day: "2026-12-07",
            startTime: "08:00", endTime: "10:00", seatNum: "015",
            submitEnc: "sec123", wfwEngineEnc: "wfw456"
        )
        XCTAssertEqual(engineEnc, md5("[roomId=202][day=2026-12-07][startTime=08:00][endTime=10:00][seatNum=015][captcha=][wyToken=][wfwEngineEnc=wfw456][sec123]"))

        XCTAssertEqual(
            ChaoxingReservationProtocol.parseSubmitResponse(
                body: #"{"success":true,"data":{"seatReserve":{"seatNum":"015","day":"2026-12-07"}}}"#,
                seatNum: "015",
                day: "2026-12-07"
            ),
            .success(seatNum: "015", day: "2026-12-07")
        )
        if case .unknown = ChaoxingReservationProtocol.parseSubmitResponse(body: #"{"success":1}"#, seatNum: "015", day: "2026-12-07") {} else {
            XCTFail("Numeric boolean must map to unknown")
        }
        if case .unknown = ChaoxingReservationProtocol.parseSubmitResponse(body: #"{"success":false,"msg":"   "}"#, seatNum: "015", day: "2026-12-07") {} else {
            XCTFail("Blank rejection msg must map to unknown")
        }
        if case .interactionRequired = ChaoxingReservationProtocol.parseSubmitResponse(body: #"{"success":false,"msg":"需要验证码验证"}"#, seatNum: "015", day: "2026-12-07") {} else {
            XCTFail("Captcha failure must require browser verification")
        }
        XCTAssertEqual(
            ChaoxingReservationProtocol.parseSubmitResponse(body: #"{"success":false,"msg":"该座已约"}"#, seatNum: "015", day: "2026-12-07"),
            .rejected("该座已约")
        )
    }

    func testLoginPolicyAndRotatedSeatHitTesting() {
        XCTAssertTrue(ChaoxingLoginPolicy.isAllowedLoginURL(URL(string: "https://office.chaoxing.com/front/third/apps/seat/index?fidEnc=a")!))
        XCTAssertTrue(ChaoxingLoginPolicy.isAllowedLoginURL(URL(string: "https://i.chaoxing.com/base")!))
        XCTAssertTrue(ChaoxingLoginPolicy.shouldReloadSeatAfterSSO(URL(string: "https://i.chaoxing.com/base/")!))
        XCTAssertFalse(ChaoxingLoginPolicy.isAllowedLoginURL(URL(string: "https://i.chaoxing.com/work")!))
        XCTAssertFalse(ChaoxingLoginPolicy.isAllowedLoginURL(URL(string: "https://evil.example/office.chaoxing.com")!))

        let cookieHeader = ChaoxingLoginPolicy.buildCookieHeader(from: [
            HTTPCookie(properties: [
                .domain: ".chaoxing.com", .path: "/", .name: "oa_uid", .value: "u1", .secure: "TRUE"
            ])!,
            HTTPCookie(properties: [
                .domain: "office.chaoxing.com", .path: "/front/third/apps/seat", .name: "oa_deptid", .value: "d1", .secure: "TRUE"
            ])!,
        ])
        XCTAssertTrue(ChaoxingLoginPolicy.hasSessionCookie(cookieHeader))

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

    func testStaleLoginAndWebLoginCannotReactivateAfterAccountChangeOrSignOut() async {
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

        // 2. Web login paused in identity check while signOut() runs.
        let enteredWeb = AsyncStream<Void>.makeStream()
        let releaseWeb = AsyncStream<Void>.makeStream()
        client.identityUser = ChaoxingUser(sno: "2207010102")
        client.onIdentity = {
            enteredWeb.continuation.finish()
            for await _ in releaseWeb.stream {}
        }

        let webTask = Task { await model.completeWebLogin(cookieHeader: "oa_uid=1; oa_deptid=2", account: account) }
        for await _ in enteredWeb.stream {}
        model.signOut()
        releaseWeb.continuation.finish()
        let webIssue = await webTask.value

        XCTAssertNotNil(webIssue)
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
}
