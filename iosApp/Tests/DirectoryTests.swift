import XCTest
import UPCPocketKit
@testable import UPCPocket

final class DirectoryTests: XCTestCase {
    func testBundledDirectoryLoadsAndFilters() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DirectoryData", withExtension: "json"))
        let raw = try String(contentsOf: url, encoding: .utf8)
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: raw))
        let tdw = directory.search(campus: "tdw", keyword: "")
        let gzk = directory.search(campus: "gzk", keyword: "")
        XCTAssertFalse(tdw.isEmpty)
        XCTAssertFalse(gzk.isEmpty)
        XCTAssertEqual(Set((tdw + gzk).map(\.id)).count, 111)
        XCTAssertTrue(tdw.contains { $0.phones.contains { $0.number == "400-640-1953" } })
        XCTAssertTrue(tdw.contains { $0.campus == "all" } && gzk.contains { $0.campus == "all" })
        XCTAssertTrue(directory.search(campus: "tdw", keyword: "普通话水平测试").contains { $0.phones.isEmpty })
        XCTAssertTrue(directory.search(campus: "tdw", keyword: "不可能匹配的关键词").isEmpty)
    }
}
