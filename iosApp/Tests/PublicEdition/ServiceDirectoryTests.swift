import UIKit
import XCTest
@testable import UPCPocket

@MainActor
final class ServiceDirectoryTests: XCTestCase {
    func testSearchAndCategories() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.filtered(category: .all, query: "  智慧树  ").map(\.id), ["learning-platforms"])
        XCTAssertEqual(directory.learningPlatforms.map { $0.map(\.id) },
                       [["zhidao", "weizhen"], ["yuketang"], ["ketangpai"]])
        XCTAssertTrue(directory.filtered(category: .official, query: "智慧树").isEmpty)
        XCTAssertTrue(directory.filtered(category: .life, query: "教室").isEmpty)
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { $0.id == "classrooms" })
        let official = directory.filtered(category: .official, query: "")
        XCTAssertTrue(official.contains { $0.id == "calendar-official" })
        XCTAssertTrue(official.allSatisfy(\.isOfficial))
        XCTAssertFalse(directory.filtered(category: .study, query: "").contains { $0.isOfficial })
        XCTAssertFalse(directory.filtered(category: .life, query: "").contains { $0.isOfficial })
        XCTAssertFalse(directory.filtered(category: .campus, query: "").contains { $0.isOfficial })
        XCTAssertTrue(directory.filtered(category: .all, query: "不存在的服务").isEmpty)
    }

    func testPinPersistenceAndExplicitEmpty() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        for item in directory.pinned { directory.togglePin(item) }
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.isEmpty)
        let item = directory.services.first { $0.id == "academic" }!
        directory.togglePin(item)
        XCTAssertEqual(ServiceDirectory(defaults: defaults).pinned.map(\.id), ["academic"])
        directory.togglePin(item)
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.isEmpty)
    }

    func testLibraryEntryKeepsItsPinAndOpensTheBranchChooser() throws {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["library"], forKey: "pinnedCampusServices")
        let directory = ServiceDirectory(defaults: defaults)

        let entry = try XCTUnwrap(directory.pinned.first)
        XCTAssertEqual(entry.id, "library")
        guard case .library = entry.route else { return XCTFail("图书馆应先打开选馆页") }
        XCTAssertEqual(directory.filtered(category: .study, query: "古镇口东区").map(\.id), ["library"])
        XCTAssertTrue(directory.filtered(category: .official, query: "图书馆").isEmpty)
    }

    func testMapPowerAndCardKeepNativeRoutes() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.pinned.map(\.id), ["classrooms", "directory", "calendar", "library"])
        guard let calendar = directory.pinned.first(where: { $0.id == "calendar" }),
              case .academicCalendar = calendar.route else { return XCTFail("校历应使用原生路由") }
        guard let contact = directory.services.first(where: { $0.id == "directory" }),
              case .directory = contact.route else { return XCTFail("通讯录应使用原生路由") }
        let map = directory.filtered(category: .campus, query: "校园地图")
        XCTAssertEqual(map.map(\.id), ["campusmap"])
        guard let campusMap = map.first, case .campusMap = campusMap.route else {
            return XCTFail("地图应使用原生路由")
        }
        let power = directory.filtered(category: .life, query: "宿舍电量")
        XCTAssertEqual(power.map(\.id), ["power"])
        guard let tangdaowan = power.first, case .power(let campus) = tangdaowan.route else {
            return XCTFail("宿舍电量应打开唐岛湾电费页")
        }
        XCTAssertEqual(campus, .tangdaowan)
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { ["power", "campusmap"].contains($0.id) })
        guard let guzhenkou = directory.services.first(where: { $0.id == "gzkpower" }),
              case .power(let gzkCampus) = guzhenkou.route else {
            return XCTFail("古镇口电费应打开原生古镇口页")
        }
        XCTAssertEqual(gzkCampus, .guzhenkou)
        guard let campusCard = directory.services.first(where: { $0.id == "campuscard" }),
              case .cardBalance = campusCard.route else {
            return XCTFail("校园卡应打开原生余额页")
        }
    }

    func testPublicEntryURLsAndVenueGuidesMatchOriginalBytes() throws {
        let directory = ServiceDirectory()
        let expected: [(String, String)] = [
            ("calendar-official", "https://jwc.upc.edu.cn/603/list.htm"),
            ("digital", "https://i.upc.edu.cn/"),
            ("jwc", "https://jwc.upc.edu.cn/"),
            ("schools", "https://www.upc.edu.cn/jxkydw.htm"),
            ("zhidao", "https://passport.zhihuishu.com/login"),
            ("weizhen", "https://upcwzedu.zhihuishu.com/"),
            ("yuketang", "https://www.yuketang.cn/web"),
            ("ketangpai", "https://www.ketangpai.com/"),
        ]
        for (id, address) in expected {
            let service = try XCTUnwrap(directory.services.first { $0.id == id })
            guard case .web(let url) = service.route else { return XCTFail("Missing web route: \(id)") }
            XCTAssertEqual(Array(url.absoluteString.utf8), Array(address.utf8), id)
        }
        XCTAssertFalse(directory.services.contains { ["cloud", "vpn"].contains($0.id) })
        let academic = try XCTUnwrap(directory.services.first { $0.id == "academic" })
        guard case .jwxtExams = academic.route else { return XCTFail("教务应打开考试页面") }
        XCTAssertFalse(directory.services.contains { ["shiguang", "gym", "pool"].contains($0.id) })
        XCTAssertEqual(Array(SportsVenue.account.utf8), Array("中国石油大学体育场馆".utf8))
        for (venue, menu, address) in [
            (SportsVenue.gym, "场地预定 → 场地预定", "https://sports.upc.edu.cn/2023/0606/c7678a405213/page.htm"),
            (SportsVenue.pool, "场地预定 → 游泳馆预定", "https://news.upc.edu.cn/info/1432/114958.htm")
        ] {
            XCTAssertEqual(Array(venue.menu.utf8), Array(menu.utf8))
            XCTAssertEqual(Array(venue.officialURL.absoluteString.utf8), Array(address.utf8))
        }
        XCTAssertTrue(LibraryBranch.allCases.allSatisfy { $0.reservationURL == nil })
    }

    func testLostFoundEntryIsPinnableSearchableAndUsesNativeRoute() throws {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)

        XCTAssertFalse(directory.pinned.contains { $0.id == "lostfound" })
        for query in ["失物招领", "寻物", "捡到"] {
            let matches = directory.filtered(category: .life, query: query)
            XCTAssertEqual(matches.map(\.id), ["lostfound"], "Query '\(query)' should match lostfound")
        }
        let item = try XCTUnwrap(directory.services.first { $0.id == "lostfound" })
        XCTAssertTrue(item.canPin)
        XCTAssertEqual(item.icon, "shippingbox")
        guard case .lostFound = item.route else { return XCTFail("失物招领应使用原生路由") }
        directory.togglePin(item)
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.contains { $0.id == "lostfound" })
    }

    func testDiningEntryIsPinnableSearchableAndUsesNativeRoute() throws {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)

        for query in ["食堂", "竹山", "档口"] {
            let matches = directory.filtered(category: .life, query: query)
            XCTAssertEqual(matches.map(\.id), ["dining"], "Query '\(query)' should match dining")
        }
        let item = try XCTUnwrap(directory.services.first { $0.id == "dining" })
        XCTAssertTrue(item.canPin)
        XCTAssertEqual(item.icon, "fork.knife")
        guard case .dining = item.route else { return XCTFail("食堂评价应使用原生路由") }
        directory.togglePin(item)
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.contains { $0.id == "dining" })
    }

    func testCourseEvalEntryIsPinnableSearchableAndUsesNativeRoute() throws {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)

        for query in ["课程评价", "评教", "雷达图"] {
            let matches = directory.filtered(category: .study, query: query)
            XCTAssertEqual(matches.map(\.id), ["course-eval"], "Query '\(query)' should match course-eval")
        }
        let item = try XCTUnwrap(directory.services.first { $0.id == "course-eval" })
        XCTAssertTrue(item.canPin)
        XCTAssertEqual(item.icon, "star.bubble")
        guard case .courseEval = item.route else { return XCTFail("课程评价应使用原生路由") }
        directory.togglePin(item)
        XCTAssertTrue(ServiceDirectory(defaults: defaults).pinned.contains { $0.id == "course-eval" })
    }

    func testServiceDirectoryAndLearningPlatformIconsAreUniqueAndValid() {
        let directory = ServiceDirectory()
        func duplicates(in items: [CampusService]) -> [String: [String]] {
            Dictionary(grouping: items, by: \.icon)
                .filter { $0.value.count > 1 }
                .mapValues { $0.map(\.id) }
        }
        XCTAssertTrue(duplicates(in: directory.defaultSections.flatMap(\.items)).isEmpty)
        XCTAssertTrue(duplicates(in: directory.filtered(category: .official, query: "")).isEmpty)
        XCTAssertTrue(duplicates(in: Array(directory.learningPlatforms.joined())).isEmpty)
        XCTAssertTrue(duplicates(in: directory.services).isEmpty)
        for service in directory.services {
            XCTAssertNotNil(UIImage(systemName: service.icon), "Invalid SF Symbol '\(service.icon)' for \(service.id)")
        }
    }

}
