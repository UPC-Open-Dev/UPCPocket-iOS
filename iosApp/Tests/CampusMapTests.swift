import XCTest
import UPCPocketKit

final class CampusMapTests: XCTestCase {
    func testBundledMapFindsCampusesPlansCyclingWithWalkingTailAndResolvesTimetableLocations() throws {
        let bundleDirectory = "CampusMapResources"
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: bundleDirectory))
        let map = try XCTUnwrap(CampusMap.companion.parse(raw: String(contentsOf: url, encoding: .utf8)).value)

        XCTAssertEqual(Set(map.campuses.map(\.id)), ["tdw", "gzk"])
        XCTAssertFalse(map.search(campus: "tdw", query: "图书馆").isEmpty)

        XCTAssertEqual(map.resolveTimetablePlace(raw: "南教110")?.place.id, "south-building")
        XCTAssertEqual(map.resolveTimetablePlace(raw: "微（６０１）教室")?.place.id, "foundation-lab-d")
        XCTAssertEqual(map.resolveTimetablePlace(raw: "微601（唐岛湾校区）")?.place.id, "foundation-lab-d")
        XCTAssertEqual(map.resolveTimetablePlace(raw: "东环102")?.place.id, "east-ring")
        XCTAssertNil(map.resolveTimetablePlace(raw: "微601（古镇口校区）"))
        XCTAssertNil(map.resolveTimetablePlace(raw: "未名楼601"))

        let result = map.routePlaces(campus: "tdw", startPlaceId: "south-gate", startPoint: nil,
                                     endPlaceId: "stadium-tennis", bike: true)
        let route = try XCTUnwrap(result.value)
        XCTAssertGreaterThan(route.meters, 100)
        XCTAssertGreaterThanOrEqual(route.walkFromIndex, 0)
        XCTAssertLessThan(Int(route.walkFromIndex), route.points.count - 1)
        XCTAssertNotNil(route.destinationEntrance)

        let dorm = try XCTUnwrap(map.routePlaces(campus: "tdw", startPlaceId: "dorm-1", startPoint: nil,
                                                endPlaceId: "south-gate", bike: true).value)
        XCTAssertGreaterThan(dorm.bikeFromIndex, 0)
        XCTAssertLessThan(Int(dorm.bikeFromIndex), dorm.points.count - 1)

        for name in ["CampusMap-Provenance", "CampusMap-ODbL", "CampusMap-MIT"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: bundleDirectory))
        }
    }
}
