import XCTest
import UPCPocketKit
@testable import UPCPocket

final class DirectoryGroupingTests: XCTestCase {
    func testBundledUnitGroupingAndCampusCounts() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DirectoryData", withExtension: "json"))
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: String(contentsOf: url, encoding: .utf8)))
        XCTAssertEqual(directory.search(campus: "all", keyword: "").count, 111)
        XCTAssertEqual(directory.search(campus: "tdw", keyword: "").count, 85)
        XCTAssertEqual(directory.search(campus: "gzk", keyword: "").count, 29)
        XCTAssertEqual(directory.unitsForCampus(campus: "all").count, 36)
        let units = directory.unitsForCampus(campus: "gzk")
        XCTAssertTrue(units.contains { $0.college })
        XCTAssertEqual(units.filter { !$0.college }.map(\.name), ["学生就业指导中心", "党委学生工作部", "体育教学部"])
        XCTAssertFalse(directory.search(campus: "all", keyword: "化工 644").isEmpty)
    }
}
