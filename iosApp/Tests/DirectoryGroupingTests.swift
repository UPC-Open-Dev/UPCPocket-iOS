import XCTest
import UPCPocketKit
@testable import UPCPocket

final class DirectoryGroupingTests: XCTestCase {
    func testBundledUnitGroupingAndCampusCounts() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DirectoryData", withExtension: "json"))
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: String(contentsOf: url, encoding: .utf8)))
        XCTAssertEqual(directory.search(campus: "all", keyword: "").count, 124)
        XCTAssertEqual(directory.search(campus: "tdw", keyword: "").count, 93)
        XCTAssertEqual(directory.search(campus: "gzk", keyword: "").count, 33)
        XCTAssertEqual(directory.unitsForCampus(campus: "all").count, 39)
        let units = directory.unitsForCampus(campus: "gzk")
        XCTAssertTrue(units.contains { $0.college })
        XCTAssertTrue(units.contains { $0.name == "学生就业指导中心" })
        XCTAssertFalse(directory.search(campus: "all", keyword: "化工 644").isEmpty)
        let dongying = try XCTUnwrap(directory.search(campus: "dy", keyword: "供暖 0546").first)
        XCTAssertEqual(dongying.name, "东营科教园区后勤与供暖")
        XCTAssertEqual(dongying.phones.map(\.number), ["0546-8392686", "0546-8392644"])
        XCTAssertFalse(directory.unitsForCampus(campus: "dy").contains { $0.college })
    }
}
