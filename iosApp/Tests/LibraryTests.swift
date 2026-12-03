import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class LibraryTests: XCTestCase {
    func testLoginPolicyOnlyAcceptsVerifiedSchoolOrigins() {
        XCTAssertTrue(LibraryLoginPolicy.allows(LibraryLoginPolicy.entry))
        let callback = "https://libspace.upc.edu.cn/remote/static/casAuth/getServiceByVerifyTicket/casLogin"
        let validCAS = URL(string: "https://cas.upc.edu.cn/cas/login?service=\(callback)")!
        XCTAssertTrue(LibraryLoginPolicy.allows(validCAS))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://cas.upc.edu.cn/cas/login?service=https://example.test")!))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://libspace.upc.edu.cn.example.test/libseat/")!))
        XCTAssertFalse(LibraryLoginPolicy.allows(URL(string: "https://libspace.upc.edu.cn:444/libseat/")!))
        XCTAssertEqual(LibraryLoginPolicy.appToken(URL(string: "https://libspace.upc.edu.cn/libseat/#/login?token=fixture%2Bvalue")!), "fixture+value")
        XCTAssertNil(LibraryLoginPolicy.appToken(URL(string: "https://libspace.upc.edu.cn/libseat/?token=one#/login?token=two")!))
        XCTAssertNil(LibraryLoginPolicy.appToken(URL(string: "\(callback)?token=unexpected")!))
    }

    func testOfflineBuildStopsBeforeTransport() async {
        let fixture = LibraryTransportFixture()
        let repository = LibraryRepository(enabled: CampusAccess.build.library, transport: fixture.send)
        XCTAssertFalse(CampusAccess.build.library)
        do {
            _ = try await repository.filters("fixture")
            XCTFail("Campus API must be disabled")
        } catch {
            XCTAssertEqual(error as? LibraryIssue, .disabled)
        }
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testLoginLayoutBookingAndCancellationThroughNativeModel() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let booking = try XCTUnwrap(model.booking)
        XCTAssertEqual(model.user?.username, "synthetic-user")
        XCTAssertEqual(model.layout?.seats.map(\.name), ["A01", "A02"])
        XCTAssertEqual(model.layout?.seats[0].column, 2)
        XCTAssertFalse(try XCTUnwrap(model.layout?.seats[1]).selectable)

        await model.perform(.reserve(booking))
        let write = try XCTUnwrap(fixture.requests.first { $0.url?.path == "/rest/v2/freeBook" })
        XCTAssertEqual(write.httpMethod, "POST")
        XCTAssertEqual(write.value(forHTTPHeaderField: "Authorization"), "fixture-seat-token")
        let body = String(decoding: try XCTUnwrap(write.httpBody), as: UTF8.self)
        XCTAssertEqual(body, "authid=&date=2026-12-02&endTime=600&seat=11&startTime=480&userId=fixture-id&username=synthetic-user")
        let expected = LibraryRepository.sign(
            method: "POST", id: try XCTUnwrap(write.value(forHTTPHeaderField: "X-request-id")),
            timestamp: try XCTUnwrap(Int64(write.value(forHTTPHeaderField: "X-request-date") ?? ""))
        )
        XCTAssertEqual(write.value(forHTTPHeaderField: "X-hmac-request-key"), expected)
        let reservation = try XCTUnwrap(model.reservations?.first)
        XCTAssertTrue(reservation.cancellable)

        await model.perform(.cancel(reservation))
        XCTAssertEqual(model.reservations, [])
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/cancel/81" }.count, 1)
        await model.loadHistory()
        XCTAssertEqual(model.history?.first?.statusLabel, "已取消")
        XCTAssertFalse(model.canLoadMoreHistory)
    }

    func testUnknownWriteDoesNotSubmitAgain() async throws {
        let fixture = LibraryTransportFixture()
        fixture.ambiguousWrite = true
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.writeUnknown.localizedDescription)
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.duplicateWrite.localizedDescription)
        XCTAssertEqual(fixture.requests.filter { $0.url?.path == "/rest/v2/freeBook" }.count, 1)
    }

    func testChangedSeatOrCaptchaPreventsSubmission() async throws {
        let fixture = LibraryTransportFixture()
        let model = try await selectedModel(fixture)
        let action = LibraryWrite.reserve(try XCTUnwrap(model.booking))
        fixture.seatStatus = "BOOKED"
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.selectionChanged.localizedDescription)
        fixture.seatStatus = "FREE"
        fixture.captcha = true
        await model.perform(action)
        XCTAssertEqual(model.feedback, LibraryIssue.captchaRequired.localizedDescription)
        XCTAssertFalse(fixture.requests.contains { $0.url?.path == "/rest/v2/freeBook" })
    }

    func testMalformedWriteResponseIsNotSuccess() {
        XCTAssertThrowsError(try LibraryRepository.parseEnvelope(Data(#"{"data":null}"#.utf8), write: true)) {
            XCTAssertEqual($0 as? LibraryIssue, .writeUnknown)
        }
        XCTAssertThrowsError(try LibraryRepository.parseEnvelope(Data(#"{"code":"12"}"#.utf8), write: true)) {
            XCTAssertEqual($0 as? LibraryIssue, .signInRequired)
        }
    }

    private func selectedModel(_ fixture: LibraryTransportFixture) async throws -> LibraryModel {
        let model = LibraryModel(enabled: true, repository: LibraryRepository(enabled: true, transport: fixture.send))
        try await model.signIn(token: "fixture-cas-token", alreadySeatToken: false, remember: false)
        await model.loadFilters()
        await model.selectRoom(try XCTUnwrap(model.rooms?.first))
        await model.selectSeat(try XCTUnwrap(model.layout?.seats.first))
        await model.chooseStart(try XCTUnwrap(model.startTimes.first))
        model.chooseEnd(try XCTUnwrap(model.endTimes.first))
        return model
    }
}

@MainActor
private final class LibraryTransportFixture {
    var requests: [URLRequest] = []
    var ambiguousWrite = false
    var captcha = false
    var seatStatus = "FREE"
    var booked = false
    var cancelled = false

    private let row = ["id": "81", "date": "2026-12-02", "begin": "08:00", "end": "10:00",
                       "location": "示例阅览室 A01", "stat": "RESERVE"]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.host, "libspace.upc.edu.cn")
        requests.append(request)
        let payload: Any
        switch url.path {
        case "/rest/ssoAuth":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "fixture-cas-token")
            payload = ["token": "fixture-seat-token"]
        case "/rest/v2/user":
            payload = ["id": "fixture-id", "username": "synthetic-user", "name": "合成用户"]
        case "/rest/v2/free/filters":
            payload = ["dates": ["2026-12-02"], "buildings": [[1, "示例馆区"]]]
        case "/rest/v2/room/stats2/1/2026-12-02":
            payload = [["roomId": 4, "room": "示例阅览室", "floor": 2]]
        case "/rest/v2/room/layoutByDate/4/2026-12-02":
            payload = ["rows": 3, "cols": 6, "layout": [
                "1002": ["id": 11, "name": "A01", "type": "seat", "enabled": true, "status": seatStatus],
                "1004": ["id": 12, "name": "A02", "type": "seat", "enabled": false, "status": "FREE"]
            ]]
        case "/rest/v2/startTimesForSeat/11/2026-12-02":
            payload = ["startTimes": [["id": 480, "value": "08:00"]]]
        case "/rest/v2/endTimesForSeat/11/2026-12-02/480":
            payload = ["endTimes": [["id": 600, "value": "10:00"]]]
        case "/rest/v2/settings":
            XCTAssertNil(url.query)
            payload = ["isCaptchaOpen": captcha]
        case "/rest/v2/freeBook":
            if ambiguousWrite { throw URLError(.timedOut) }
            booked = true
            payload = NSNull()
        case "/rest/v2/user/reservations":
            payload = booked && !cancelled ? [row] : NSNull()
        case "/rest/v2/cancel/81":
            XCTAssertEqual(request.httpMethod, "GET")
            cancelled = true
            payload = NSNull()
        case "/rest/v2/history/1/50":
            payload = ["count": 1, "reservations": [row.merging(["stat": "CANCEL"]) { _, new in new }]]
        default:
            XCTFail("Unexpected synthetic protocol route: \(url.path)")
            throw URLError(.badServerResponse)
        }
        let body = try JSONSerialization.data(withJSONObject: ["status": "success", "data": payload])
        return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}
