import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class LibrarySeatPresentationTests: XCTestCase {
    func testMinimumCellWidthAndColumnCountAdaptToLabelLengthAndFontScale() {
        let shortMin = LibrarySeatPresentation.minimumCellWidth(for: ["001", "002", "100"])
        XCTAssertEqual(shortMin, 74)
        XCTAssertEqual(
            LibrarySeatPresentation.columnCount(availableWidth: 328, fontScale: 1, minimumCellWidth: shortMin),
            4
        )

        let mediumMin = LibrarySeatPresentation.minimumCellWidth(for: ["A-001", "B1024"])
        XCTAssertEqual(mediumMin, 96)
        XCTAssertEqual(
            LibrarySeatPresentation.columnCount(availableWidth: 328, fontScale: 1, minimumCellWidth: mediumMin),
            3
        )

        let longMin = LibrarySeatPresentation.minimumCellWidth(for: ["A-001-006", "Q-001-023"])
        XCTAssertEqual(longMin, 136)
        XCTAssertEqual(
            LibrarySeatPresentation.columnCount(availableWidth: 328, fontScale: 1, minimumCellWidth: longMin),
            2
        )
        XCTAssertEqual(
            LibrarySeatPresentation.columnCount(availableWidth: 328, fontScale: 1.3, minimumCellWidth: longMin),
            1
        )

        let wideMin = LibrarySeatPresentation.minimumCellWidth(for: ["靠窗独立桌位A"])
        XCTAssertEqual(wideMin, 160)
    }

    func testSortSeatsOrdersNumericBeforeTextPreservingLeadingZeros() {
        let raw = [
            (id: "6", name: "010"),
            (id: "5", name: "B02"),
            (id: "4", name: "002"),
            (id: "3", name: "a01"),
            (id: "2", name: "100"),
            (id: "1", name: "A01")
        ]
        let sorted = LibrarySeatPresentation.sortSeats(raw, name: \.name, stableID: \.id)
        XCTAssertEqual(sorted.map(\.name), ["002", "010", "100", "A01", "a01", "B02"])
    }

    func testHiddenSeatsStorePersistsIsolatesByRoomAndProtectsCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hidden-seats-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("hidden-seats-v1.json")

        let store = LibraryHiddenSeatsStore(fileURL: fileURL)
        let s1 = LibraryHiddenSeat(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10", seatID: "a", nameSnapshot: "010")
        let s2 = LibraryHiddenSeat(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10", seatID: "b", nameSnapshot: "002")
        let sOtherRoom = LibraryHiddenSeat(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "11", seatID: "a", nameSnapshot: "010")
        let sChaoxing = LibraryHiddenSeat(system: LibraryHiddenSeat.systemChaoxingSeat, buildingID: "1", roomID: "10", seatID: "001", nameSnapshot: "001")
        let sEngine = LibraryHiddenSeat(system: LibraryHiddenSeat.systemChaoxingSeatEngine, buildingID: "1", roomID: "10", seatID: "001", nameSnapshot: "001")

        XCTAssertTrue(store.hide(s1))
        XCTAssertTrue(store.hide(s2))
        XCTAssertTrue(store.hide(sOtherRoom))
        XCTAssertTrue(store.hide(sChaoxing))
        XCTAssertTrue(store.hide(sEngine))

        let reloaded = LibraryHiddenSeatsStore(fileURL: fileURL)
        XCTAssertEqual(
            reloaded.entries(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10").map(\.nameSnapshot),
            ["002", "010"]
        )
        XCTAssertEqual(
            reloaded.hiddenIDs(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "11"),
            ["a"]
        )
        XCTAssertEqual(
            reloaded.hiddenIDs(system: LibraryHiddenSeat.systemChaoxingSeat, buildingID: "1", roomID: "10"),
            ["001"]
        )
        XCTAssertEqual(
            reloaded.hiddenIDs(system: LibraryHiddenSeat.systemChaoxingSeatEngine, buildingID: "1", roomID: "10"),
            ["001"]
        )

        XCTAssertTrue(reloaded.restore(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10", seatID: "b"))
        XCTAssertEqual(
            reloaded.hiddenIDs(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10"),
            ["a"]
        )
        XCTAssertTrue(reloaded.restoreAll(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10"))
        XCTAssertTrue(reloaded.entries(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10").isEmpty)
        XCTAssertEqual(reloaded.hiddenIDs(system: LibraryHiddenSeat.systemChaoxingSeat, buildingID: "1", roomID: "10"), ["001"])

        // Corrupt JSON must surface storageIssue and refuse to overwrite original file
        let corruptBytes = Data("{broken".utf8)
        try corruptBytes.write(to: fileURL)
        let corruptStore = LibraryHiddenSeatsStore(fileURL: fileURL)
        XCTAssertTrue(corruptStore.entries(system: LibraryHiddenSeat.systemLibseat, buildingID: "1", roomID: "10").isEmpty)
        XCTAssertNotNil(corruptStore.storageIssue)
        XCTAssertFalse(corruptStore.hide(s1))
        XCTAssertEqual(try Data(contentsOf: fileURL), corruptBytes)
    }
}
