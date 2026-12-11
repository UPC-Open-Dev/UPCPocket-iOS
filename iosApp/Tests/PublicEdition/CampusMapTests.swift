import XCTest
import UPCPocketKit
@testable import UPCPocket

final class CampusMapTests: XCTestCase {
    func testPublicBuildHasNoBundledMapAndParsingFailsClosed() {
        for ext in ["json", "lzma"] {
            XCTAssertNil(Bundle.main.url(forResource: "campus_map", withExtension: ext, subdirectory: "CampusMapResources"))
        }
        let map = CampusMap.companion.parse(raw: "{}")
        XCTAssertNil(map.value)
        XCTAssertEqual(PocketIssue(sharedCode: map.error?.name), .closedSource)
    }
}
