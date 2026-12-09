import XCTest
import UPCPocketKit
@testable import UPCPocket

final class CampusMapTests: XCTestCase {
    func testPublicBuildHasNoBundledMapAndParsingFailsClosed() {
        XCTAssertNil(Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: "CampusMapResources"))
        let map = CampusMap.companion.parse(raw: "{}")
        XCTAssertNil(map.value)
        XCTAssertEqual(PocketIssue(sharedCode: map.error?.name), .closedSource)
    }
}
