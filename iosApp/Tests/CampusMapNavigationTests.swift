import XCTest
@testable import UPCPocket

@MainActor
final class CampusMapNavigationTests: XCTestCase {
    func testMapPlaceholderPreservesTheDeepLinkRequest() {
        let model = CampusNavigationModel(preferredCampus: .guzhenkou)
        let request = CampusMapRequest.timetableText("示例教学楼")
        model.load(initialRequest: request)

        XCTAssertEqual(model.campus, .guzhenkou)
        XCTAssertEqual(model.unresolvedRequest, request)
        XCTAssertTrue(model.notice?.contains("闭源") == true)
    }
}
