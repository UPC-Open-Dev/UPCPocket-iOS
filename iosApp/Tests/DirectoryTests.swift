import XCTest
import UPCPocketKit
@testable import UPCPocket

final class DirectoryTests: XCTestCase {
    func testBundledDirectoryLoadsFiltersAndResolvesMapTargets() throws {
        let dirURL = try XCTUnwrap(Bundle.main.url(forResource: "DirectoryData", withExtension: "json"))
        let dirRaw = try String(contentsOf: dirURL, encoding: .utf8)
        let directory = try XCTUnwrap(CampusDirectory.companion.parse(raw: dirRaw))

        let tdw = directory.search(campus: "tdw", keyword: "")
        let gzk = directory.search(campus: "gzk", keyword: "")
        XCTAssertFalse(tdw.isEmpty)
        XCTAssertFalse(gzk.isEmpty)
        let allOffices = Dictionary(
            (tdw + gzk).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        ).values
        XCTAssertEqual(allOffices.count, 111)

        XCTAssertTrue(tdw.contains { $0.phones.contains { $0.number == "400-640-1953" } })
        XCTAssertTrue(tdw.contains { $0.campus == "all" } && gzk.contains { $0.campus == "all" })
        XCTAssertTrue(directory.search(campus: "tdw", keyword: "普通话水平测试").contains { $0.phones.isEmpty })
        XCTAssertTrue(directory.search(campus: "tdw", keyword: "不可能匹配的关键词").isEmpty)

        let mapURL = try XCTUnwrap(
            Bundle.main.url(forResource: "campus_map", withExtension: "json", subdirectory: "CampusMapResources")
        )
        let campusMap = try XCTUnwrap(CampusMap.companion.parse(raw: String(contentsOf: mapURL, encoding: .utf8)).value)

        let mappedOffices = allOffices.filter { $0.mapTarget != nil }
        XCTAssertEqual(mappedOffices.count, 72)
        for office in mappedOffices {
            let target = try XCTUnwrap(office.mapTarget)
            XCTAssertNotNil(
                campusMap.resolvePlace(campus: target.campus, placeId: target.placeId),
                "Expected valid map place for \(office.id) -> \(target.campus)/\(target.placeId)"
            )
        }
    }
}
