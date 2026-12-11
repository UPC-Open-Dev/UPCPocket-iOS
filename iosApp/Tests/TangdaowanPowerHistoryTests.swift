import XCTest
@testable import UPCPocket

@MainActor
final class TangdaowanPowerHistoryTests: XCTestCase {
    func testClassificationAndPairingUseExactCatalogValues() {
        let names = ["08号楼(8)", "08号楼空调(48)", "01号楼(1)"]
        XCTAssertEqual(TangdaowanMeter.kind(of: names[1]), .airConditioner)
        XCTAssertEqual(TangdaowanMeter.displayBuilding("08号楼（8）"), "08号楼")
        XCTAssertEqual(TangdaowanMeter.room.pairedBuilding(from: names[1], candidates: names), names[0])
        XCTAssertEqual(TangdaowanMeter.airConditioner.pairedBuilding(from: names[0], candidates: names), names[1])
        XCTAssertNil(TangdaowanMeter.airConditioner.pairedBuilding(from: names[2], candidates: names))
        XCTAssertEqual(TangdaowanMeter.airConditioner.pairedBuilding(from: names[0], candidates: TangdaowanMeter.offlinePairBuildings), names[1])
        XCTAssertNil(TangdaowanMeter.airConditioner.pairedBuilding(from: names[2], candidates: TangdaowanMeter.offlinePairBuildings))
    }

    func testEightHourBoundaryClockRollbackAndSixtyPoints() {
        let first = reading(hour: 0)
        let replacement = reading(hour: 7)
        XCTAssertEqual(TangdaowanPowerHistory.merge([first], with: replacement), [replacement])
        let next = reading(hour: 15)
        XCTAssertEqual(TangdaowanPowerHistory.merge([replacement], with: next), [replacement, next])
        XCTAssertEqual(TangdaowanPowerHistory.merge([replacement, next], with: first), [first, replacement, next])
        let samples = (0..<62).map { reading(hour: $0 * 8) }
        let capped = samples.reduce(into: [PowerEntry]()) { $0 = TangdaowanPowerHistory.merge($0, with: $1) }
        XCTAssertEqual(capped, Array(samples.suffix(60)))
    }

    func testLegacyMigrationAndSeparateTargetsPersist() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tangdaowan-power-history-v1.json")
        let legacy = reading(hour: 0)
        let ac = reading(hour: 1, building: "08号楼空调(48)")
        let otherRoom = reading(hour: 2, room: "102")
        let history = TangdaowanPowerHistory(file: url)
        history.restore(legacy: legacy)
        history.rememberBuildings(["08号楼(8)", "08号楼空调(48)"])
        history.record(ac)
        history.record(otherRoom)
        let reopened = TangdaowanPowerHistory(file: url)
        reopened.restore(legacy: legacy)
        XCTAssertEqual(reopened.knownBuildings, ["08号楼(8)", "08号楼空调(48)"])
        XCTAssertEqual(reopened.latest(.room), otherRoom)
        XCTAssertEqual(reopened.latest(.airConditioner), ac)
        XCTAssertEqual(reopened.series(for: otherRoom), [otherRoom])
        XCTAssertEqual(reopened.series(for: legacy), [legacy])
        XCTAssertEqual(reopened.series(for: ac), [ac])
        reopened.clear(.room)
        XCTAssertNil(reopened.latest(.room))
        XCTAssertEqual(reopened.latest(.airConditioner), ac)
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #if !targetEnvironment(simulator)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey] as? FileProtectionType,
                       .completeUntilFirstUserAuthentication)
        #endif
    }

    private func reading(hour: Int, building: String = "08号楼(8)", room: String = "101") -> PowerEntry {
        PowerEntry(building: building, room: room, kwh: "12.5",
                   recordedAt: Date(timeIntervalSince1970: Double(10_000_000 + hour * 3600)))
    }
}
