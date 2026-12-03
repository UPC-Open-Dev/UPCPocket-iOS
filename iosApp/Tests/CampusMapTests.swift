import XCTest
@testable import UPCPocket
import UPCPocketKit

final class CampusMapTests: XCTestCase {
    func testBundledMapFindsCampusesAndPlansCyclingWithWalkingTail() throws {
        let bundleDirectory = "CampusMapResources"
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: bundleDirectory))
        let map = try XCTUnwrap(CampusMap.companion.parse(raw: String(contentsOf: url, encoding: .utf8)).value)

        XCTAssertEqual(Set(map.campuses.map(\.id)), ["tdw", "gzk"])
        XCTAssertFalse(map.search(campus: "tdw", query: "图书馆").isEmpty)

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

    func testRouteProgressFindsTurnAndArrivalOnAnLShapedPath() throws {
        let origin = MapPoint(lon: 120, lat: 35)
        let corner = MapPoint(lon: 120, lat: 35.00054)
        let destination = MapPoint(lon: 120.00066, lat: 35.00054)
        let route = MapRoute(points: [origin, corner, destination], meters: 120, seconds: 89,
                             bikeFromIndex: -1, walkFromIndex: -1, destinationEntrance: nil)
        let geometry = try XCTUnwrap(CampusRouteProgress(route: route))

        let initial = geometry.position(at: MapPoint(lon: 120, lat: 35.00018), near: 0, maximumAdvance: 65)
        let turn = geometry.nextStep(after: initial.alongRoute)
        XCTAssertEqual(turn.action, .right)
        XCTAssertEqual(turn.distance, 40, accuracy: 1)
        XCTAssertEqual(initial.distanceFromRoute, 0, accuracy: 0.01)

        let finish = geometry.position(at: destination, near: 70, maximumAdvance: 65)
        XCTAssertEqual(finish.alongRoute, geometry.length, accuracy: 0.01)
        XCTAssertEqual(finish.distanceToEnd, 0, accuracy: 0.01)
        XCTAssertEqual(geometry.nextStep(after: finish.alongRoute).action, .destination)
    }

    func testProgressStaysOnCurrentLegWhenRouteDoublesBack() throws {
        let route = MapRoute(points: [
            MapPoint(lon: 120, lat: 35),
            MapPoint(lon: 120, lat: 35.001),
            MapPoint(lon: 120.00007, lat: 35.001),
            MapPoint(lon: 120.00007, lat: 35)
        ], meters: 230, seconds: 168, bikeFromIndex: -1, walkFromIndex: -1, destinationEntrance: nil)
        let geometry = try XCTUnwrap(CampusRouteProgress(route: route))
        let current = geometry.position(at: MapPoint(lon: 120.00006, lat: 35.0002), near: 18, maximumAdvance: 65)
        XCTAssertEqual(current.alongRoute, 22, accuracy: 1)
        XCTAssertGreaterThan(current.distanceFromRoute, 4)
    }

    func testHeadingUpProjectsEastAheadAndWrapsCompassAtNorth() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "campus_map", withExtension: "json",
                                                subdirectory: "CampusMapResources"))
        let map = try XCTUnwrap(CampusMap.companion.parse(raw: String(contentsOf: url, encoding: .utf8)).value)
        let campus = try XCTUnwrap(map.campuses.first)
        let center = MapPoint(lon: 120.173, lat: 35.939)
        let east = MapPoint(lon: 120.1733, lat: 35.939)
        let viewport = CampusMapViewport(campus: campus, fitting: [center])
        let northUp = viewport.projection(size: CGSize(width: 390, height: 750), scale: 1,
                                          offset: .zero, heading: 0, padding: .zero)
        let headingUp = viewport.projection(size: CGSize(width: 390, height: 750), scale: 1,
                                            offset: .zero, heading: 90, padding: .zero)
        XCTAssertGreaterThan(northUp(east).x, northUp(center).x)
        XCTAssertEqual(headingUp(east).x, headingUp(center).x, accuracy: 0.01)
        XCTAssertLessThan(headingUp(east).y, headingUp(center).y)
        XCTAssertEqual(CampusRouteProgress.headingChange(from: 358, to: 2), 4)
    }
}
