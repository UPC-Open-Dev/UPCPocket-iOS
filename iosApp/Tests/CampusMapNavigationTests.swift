import XCTest
import UPCPocketKit
@testable import UPCPocket

@MainActor
final class CampusMapNavigationTests: XCTestCase {
    private static let syntheticMapJSON = """
    {
      "version": 1,
      "campuses": [
        {
          "id": "tdw",
          "name": "唐岛湾",
          "bounds": [0.0, 0.0, 0.01, 0.01],
          "areas": [[[0.0, 0.0], [0.01, 0.0], [0.01, 0.01], [0.0, 0.01]]],
          "geometry": [
            {"kind": "building", "points": [[0.0005, 0.0005], [0.0015, 0.0005], [0.0015, 0.0015], [0.0005, 0.0015]]}
          ],
          "places": [
            {"id": "south-building", "name": "南教楼", "kind": "teaching", "aliases": ["南教"], "point": [0.001, 0.001], "confidence": "osm"},
            {"id": "south-east", "name": "南教东门", "kind": "entrance", "aliases": [], "point": [0.0016, 0.001], "accessPoint": [0.002, 0.001], "parentId": "south-building", "confidence": "surveyed"},
            {"id": "library", "name": "图书馆", "kind": "library", "aliases": ["图书"], "point": [0.004, 0.004], "confidence": "osm"},
            {"id": "lib-north", "name": "图书馆北门", "kind": "entrance", "aliases": [], "point": [0.004, 0.003], "accessPoint": [0.004, 0.002], "parentId": "library", "confidence": "surveyed"},
            {"id": "lib-south", "name": "图书馆南门", "kind": "entrance", "aliases": [], "point": [0.003, 0.002], "accessPoint": [0.003, 0.001], "parentId": "library", "confidence": "surveyed"}
          ],
          "network": {
            "nodes": [
              {"id": "n1", "point": [0.002, 0.001]},
              {"id": "n2", "point": [0.003, 0.001]},
              {"id": "n3", "point": [0.004, 0.001]},
              {"id": "n4", "point": [0.004, 0.002]}
            ],
            "edges": [
              {"from": "n1", "to": "n2", "walk": true, "bike": true},
              {"from": "n2", "to": "n1", "walk": true, "bike": true},
              {"from": "n2", "to": "n3", "walk": true, "bike": true},
              {"from": "n3", "to": "n2", "walk": true, "bike": true},
              {"from": "n3", "to": "n4", "walk": true, "bike": false},
              {"from": "n4", "to": "n3", "walk": true, "bike": false}
            ]
          }
        },
        {
          "id": "gzk",
          "name": "古镇口",
          "bounds": [0.0, 0.0, 0.01, 0.01],
          "areas": [[[0.0, 0.0], [0.01, 0.0], [0.01, 0.01], [0.0, 0.01]]],
          "geometry": [],
          "places": [
            {"id": "gzk-admin", "name": "综合楼", "kind": "office", "aliases": [], "point": [0.005, 0.005], "confidence": "osm"}
          ],
          "network": {"nodes": [], "edges": []}
        }
      ]
    }
    """

    private func makeSyntheticMap() throws -> CampusMap {
        try XCTUnwrap(CampusMap.companion.parse(raw: Self.syntheticMapJSON).value)
    }

    func testHeadingSmoothingWrapsAcrossNorthAndFixSelectionHoldsPreciseFix() {
        let smoothed = CampusHeadingSmoother.smooth(previous: 350, next: 10, fraction: 0.5)
        XCTAssertEqual(smoothed, 0.0, accuracy: 0.01)

        var selection = CampusFixSelection()
        let good = CampusFix(point: MapPoint(lon: 0.002, lat: 0.001), accuracy: 5, uptimeMillis: 10_000, precise: true, bearing: nil)
        let degraded = CampusFix(point: MapPoint(lon: 0.0021, lat: 0.001), accuracy: 20, uptimeMillis: 12_000, precise: true, bearing: nil)

        selection.offer(good)
        XCTAssertEqual(selection.current(nowMillis: 11_000), good)

        selection.offer(degraded)
        XCTAssertEqual(selection.current(nowMillis: 13_000), good)
        XCTAssertEqual(selection.current(nowMillis: 16_000), degraded)
        XCTAssertNil(selection.current(nowMillis: 30_000))
    }

    func testRouteTrackerGeneratesTurnCuesBikeHandoffAndArrivalGuidance() {
        // Right turn (~90 deg) at n3, bike->walk handoff at index 2, arrival at index 3
        let route = MapRoute(
            points: [
                MapPoint(lon: 0.002, lat: 0.001),
                MapPoint(lon: 0.003, lat: 0.001),
                MapPoint(lon: 0.004, lat: 0.001),
                MapPoint(lon: 0.004, lat: 0.002),
            ],
            meters: 333,
            seconds: 120,
            bikeFromIndex: 0,
            walkFromIndex: 2,
            destinationEntrance: "图书馆北门",
            destinationEntranceId: "lib-north",
            startFromEntrance: false
        )
        let tracker = CampusRouteTracker(route: route, bikeRequested: true, destinationName: "图书馆")
        XCTAssertTrue(tracker.modeIsBike(at: 50))
        XCTAssertFalse(tracker.modeIsBike(at: tracker.distances[2] + 5))

        let earlyGuidance = tracker.guidance(along: 10)
        XCTAssertEqual(earlyGuidance.turnKind, .straight)
        XCTAssertEqual(earlyGuidance.instruction, "沿当前道路直行")

        let beforeHandoff = tracker.guidance(along: tracker.distances[2] - 25)
        XCTAssertEqual(beforeHandoff.turnKind, .walkHandoff)
        XCTAssertEqual(beforeHandoff.instruction, "请下车步行")

        let nearEnd = tracker.guidance(along: tracker.totalMeters - 20)
        XCTAssertEqual(nearEnd.turnKind, .arrive)
        XCTAssertEqual(nearEnd.instruction, "到达图书馆北门")

        // Route turning left (-90 deg) emits leftward guidance
        let leftTurn = MapRoute(
            points: [
                MapPoint(lon: 0.002, lat: 0.001),
                MapPoint(lon: 0.003, lat: 0.001),
                MapPoint(lon: 0.003, lat: 0.002),
            ],
            meters: 222,
            seconds: 165,
            bikeFromIndex: -1,
            walkFromIndex: -1,
            destinationEntrance: nil,
            destinationEntranceId: nil,
            startFromEntrance: false
        )
        let leftTracker = CampusRouteTracker(route: leftTurn, bikeRequested: false, destinationName: "图书馆")
        let preTurn = leftTracker.guidance(along: leftTracker.distances[1] - 30)
        XCTAssertEqual(preTurn.turnKind, .left)
        XCTAssertEqual(preTurn.instruction, "向左转")
    }

    func testNavigationModelResolvesTimetableAndDirectoryTargetsPreviewIndoorOffRouteRerouteAndArrival() throws {
        let map = try makeSyntheticMap()
        var clockMs: Int64 = 100_000

        // 1. Exact target cross-campus switch
        let exactModel = CampusNavigationModel(
            preferredCampus: .tangdaowan,
            nowMillis: { clockMs },
            engineLoader: { map }
        )
        exactModel.load(initialRequest: .exact(campus: .guzhenkou, placeId: "gzk-admin", label: "综合楼"))
        XCTAssertEqual(exactModel.campus, .guzhenkou)
        XCTAssertEqual(exactModel.end?.id, "gzk-admin")
        XCTAssertNil(exactModel.unresolvedRequest)

        // 2. Unresolved timetable location keeps unresolved banner and pre-fills search query
        let unresolvedModel = CampusNavigationModel(
            preferredCampus: .tangdaowan,
            nowMillis: { clockMs },
            engineLoader: { map }
        )
        unresolvedModel.load(initialRequest: .timetableText("未名楼601"))
        XCTAssertNil(unresolvedModel.end)
        XCTAssertEqual(unresolvedModel.query, "未名楼601")
        XCTAssertNotNil(unresolvedModel.unresolvedRequest)

        // 3. Timetable jump + preview + indoor departure + pause + reroute + 2-fix arrival
        var rerouteCalls: [(lon: Double, bike: Bool, preferredEntranceId: String?)] = []
        let model = CampusNavigationModel(
            preferredCampus: .guzhenkou,
            nowMillis: { clockMs },
            engineLoader: { map },
            customPlanner: { campus, startPlaceID, startPoint, endPlaceID, bike, preferredEntranceID in
                if let startPoint {
                    rerouteCalls.append((startPoint.lon, bike, preferredEntranceID))
                }
                return map.routePlacesWithPreference(
                    campus: campus,
                    startPlaceId: startPlaceID,
                    startPoint: startPoint,
                    endPlaceId: endPlaceID,
                    bike: bike,
                    preferredEntranceId: preferredEntranceID
                )
            }
        )
        model.load(initialRequest: .timetableText("图书馆"))
        XCTAssertEqual(model.campus, .tangdaowan)
        XCTAssertEqual(model.end?.id, "library")

        // Preview from indoor building -> sets startFromEntrance = true
        model.useCurrentLocationStart()
        model.updatePosition(CampusFix(point: MapPoint(lon: 0.001, lat: 0.001), accuracy: 8, uptimeMillis: clockMs, precise: true, bearing: nil))
        model.planPreview()
        XCTAssertEqual(model.status, .ready)
        XCTAssertEqual(model.route?.startFromEntrance, true)

        // Start navigation while indoor -> stays navigating with indoor departure notice
        model.startNavigation(currentFix: CampusFix(point: MapPoint(lon: 0.001, lat: 0.001), accuracy: 8, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(model.status, .navigating)
        XCTAssertEqual(model.notice, "请从楼门走到室外，路线将随定位更新")

        // Leave campus -> pauses navigation
        clockMs += 2_000
        model.updatePosition(CampusFix(point: MapPoint(lon: 0.5, lat: 0.5), accuracy: 8, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(model.status, .waitingLocation)
        XCTAssertEqual(model.notice, "已离开当前校区，导航已暂停")

        // Re-enter campus near outdoor building exit along the route -> matches progress cleanly
        clockMs += 2_000
        model.updatePosition(CampusFix(point: MapPoint(lon: 0.00205, lat: 0.001), accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(model.status, .navigating)
        XCTAssertNotNil(model.routeProgressMeters)
        let preferredEntrance = try XCTUnwrap(model.route?.destinationEntranceId)

        // Off-route hysteresis: 3 off-route fixes (~33m north of road, within 50m snap limit) over >= 4s trigger reroute preserving preferred entrance
        let offRoutePoint = MapPoint(lon: 0.0021, lat: 0.0013)
        rerouteCalls.removeAll()
        clockMs += 2_000
        model.updatePosition(CampusFix(point: offRoutePoint, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertTrue(rerouteCalls.isEmpty)
        XCTAssertEqual(model.status, .waitingLocation)
        clockMs += 2_000
        model.updatePosition(CampusFix(point: offRoutePoint, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertTrue(rerouteCalls.isEmpty)
        clockMs += 3_000
        model.updatePosition(CampusFix(point: offRoutePoint, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(rerouteCalls.count, 1)
        XCTAssertEqual(rerouteCalls[0].preferredEntranceId, preferredEntrance)
        XCTAssertEqual(model.status, .navigating)

        // Walk back along rerouted path to destination entrance -> 2 fixes within threshold confirm arrival
        let endPoint = try XCTUnwrap(model.route?.points.last)
        let approachPoints = [
            MapPoint(lon: 0.0023, lat: 0.001),
            MapPoint(lon: 0.0026, lat: 0.001),
            MapPoint(lon: 0.00285, lat: 0.001),
            MapPoint(lon: 0.003, lat: 0.0012),
            MapPoint(lon: 0.003, lat: 0.0015),
            MapPoint(lon: 0.003, lat: 0.0018),
        ]
        for point in approachPoints {
            clockMs += 15_000
            model.updatePosition(CampusFix(point: point, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
            XCTAssertEqual(model.status, .navigating)
        }
        clockMs += 10_000
        model.updatePosition(CampusFix(point: endPoint, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(model.status, .navigating)
        clockMs += 1_000
        model.updatePosition(CampusFix(point: endPoint, accuracy: 5, uptimeMillis: clockMs, precise: true, bearing: nil))
        XCTAssertEqual(model.status, .arrived)
    }

    @MainActor
    func testAsyncLoadAndAsyncPreviewRoutingUpdatesRevision() async throws {
        let model = CampusNavigationModel(preferredCampus: .tangdaowan, asyncRouting: true)
        await model.loadAsync(initialRequest: nil)
        guard let campus = model.campusData else {
            return XCTFail("Expected bundled campus map to load asynchronously")
        }
        let firstPlace = try XCTUnwrap(campus.places.first)
        model.query = firstPlace.name
        XCTAssertTrue(model.searchResults.contains { $0.id == firstPlace.id })
        XCTAssertEqual(model.previewRouteRevision, 0)

        let routingModel = CampusNavigationModel(
            preferredCampus: .tangdaowan,
            engineLoader: { CampusMap.companion.parse(raw: Self.syntheticMapJSON).value },
            asyncRouting: true
        )
        await routingModel.loadAsync(initialRequest: nil)
        let syntheticCampus = try XCTUnwrap(routingModel.campusData)
        let origin = try XCTUnwrap(syntheticCampus.places.first { $0.id == "south-building" })
        let destination = try XCTUnwrap(syntheticCampus.places.first { $0.id == "library" })
        routingModel.choosePlace(origin, asStart: true)
        routingModel.choosePlace(destination, asStart: false)
        routingModel.planPreview()
        for _ in 0..<100 where routingModel.status == .planning {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(routingModel.status, .ready)
        XCTAssertNotNil(routingModel.route)
        XCTAssertEqual(routingModel.previewRouteRevision, 1)
    }
}
