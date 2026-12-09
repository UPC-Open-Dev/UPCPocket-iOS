import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class LibraryTests: XCTestCase {
    func testImmediateBookingMatchesActualStartAndLocationVariants() {
        let room = LibraryRoom(id: "4", name: "示例阅览室", floor: 2)
        let seat = LibrarySeat(id: "11", name: "A01", row: 1, column: 2, enabled: true,
                               campusOnly: false, status: "FREE")
        let booking = LibraryBooking(room: room, date: "2026-12-02", seat: seat,
                                     start: LibraryTime(id: "-1", label: "现在"),
                                     end: LibraryTime(id: "600", label: "10:00"))
        func record(_ location: String, seatID: String? = nil, roomID: String? = nil,
                    roomName: String? = nil, seatName: String? = nil) -> LibraryReservation {
            LibraryReservation(id: "90", date: "2026-12-02", begin: "09:05", end: "10:00",
                               location: location, status: "RESERVE", seatID: seatID, roomID: roomID,
                               roomName: roomName, seatName: seatName)
        }

        XCTAssertTrue(record("A01").matches(booking))
        XCTAssertTrue(record("示例阅览室 A01").matches(booking))
        XCTAssertTrue(record("唐岛湾 示例阅览室-A01").matches(booking))
        XCTAssertFalse(record("示例阅览室 A010").matches(booking))
        XCTAssertFalse(record("示例阅览室 A01-").matches(booking))
        XCTAssertFalse(record("其他阅览室 A01").matches(booking))
        XCTAssertTrue(record("A01", seatID: "11").matches(booking))
        XCTAssertFalse(record("A01", seatID: "12").matches(booking))
        XCTAssertFalse(record("A01", roomID: "5").matches(booking))
        XCTAssertTrue(record("A01", roomName: "示例阅览室", seatName: "A01").matches(booking))
        XCTAssertFalse(record("A01", roomName: "其他阅览室", seatName: "A01").matches(booking))
        XCTAssertFalse(record("A01", seatName: "A02").matches(booking))
    }

    func testMapFitsDifferentWindowsAndPreservesCoordinateGaps() {
        let seats = [
            LibrarySeat(id: "1", name: "A01", row: 0, column: 0, enabled: true, campusOnly: false, status: "FREE"),
            LibrarySeat(id: "2", name: "A02", row: 19, column: 29, enabled: true, campusOnly: false, status: "FREE")
        ]
        let layout = LibraryLayout(rows: 19, columns: 29, seats: seats)
        let windows = [CGSize(width: 350, height: 680), CGSize(width: 920, height: 390),
                       CGSize(width: 1000, height: 750), CGSize(width: 280, height: 750)]
        for window in windows {
            let map = LibrarySeatMapGeometry(layout: layout, viewport: window)
            let first = map.position(of: seats[0], zoom: 1, offset: .zero)
            let last = map.position(of: seats[1], zoom: 1, offset: .zero)
            XCTAssertGreaterThan(first.x, 0)
            XCTAssertGreaterThan(first.y, 0)
            XCTAssertLessThan(last.x, window.width)
            XCTAssertLessThan(last.y, window.height)
            XCTAssertEqual(last.x - first.x, 29 * map.fitCell, accuracy: 0.001)
            XCTAssertEqual(last.y - first.y, 19 * map.fitCell, accuracy: 0.001)
            XCTAssertEqual(map.clampOffset(CGSize(width: 10000, height: -10000), zoom: 1), .zero)
        }
    }

    func testDenseSeatMapOpensAtLegibleScaleAndCanFitTheRoom() {
        let layout = LibraryLayout(rows: 19, columns: 29, seats: [])
        let map = LibrarySeatMapGeometry(layout: layout, viewport: CGSize(width: 300, height: 420))
        XCTAssertLessThan(map.fitCell, 24)
        XCTAssertEqual(map.fitCell * map.readableZoom(labelLength: 3), 26, accuracy: 0.001)
        XCTAssertEqual(map.clampZoom(1), 1)
    }

    func testPublicBuildHasNoLibraryEntryURLs() {
        XCTAssertEqual(LibraryBranch.allCases.count, 3)
        XCTAssertTrue(LibraryBranch.allCases.allSatisfy { $0.reservationURL == nil })
    }

    func testLibraryParsersAndRequestsFailClosed() async {
        XCTAssertThrowsError(try LibraryRepository.parseLayout([:])) {
            XCTAssertEqual($0 as? PocketIssue, .closedSource)
        }
        XCTAssertThrowsError(try LibraryRepository.parseEnvelope(Data(), write: true)) {
            XCTAssertEqual($0 as? PocketIssue, .closedSource)
        }

        let repo = LibraryRepository()
        do {
            _ = try await repo.authenticate("synthetic", alreadySeatToken: false)
            XCTFail("Expected the library login to fail closed")
        } catch {
            XCTAssertEqual(error as? PocketIssue, .closedSource)
        }
        do {
            _ = try await repo.rooms("synthetic", building: "1", date: "2026-12-08")
            XCTFail("Expected the seat query to fail closed")
        } catch {
            XCTAssertEqual(error as? PocketIssue, .closedSource)
        }
    }
}
