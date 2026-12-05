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
                       [["zhidao", "weizhen"], ["yuketang"], ["ketangpai"], ["cloud", "vpn"]])
        XCTAssertTrue(directory.filtered(category: .official, query: "智慧树").isEmpty)
        XCTAssertTrue(directory.filtered(category: .life, query: "教室").isEmpty)
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { $0.id == "classrooms" })
        let official = directory.filtered(category: .official, query: "")
        XCTAssertTrue(official.contains { $0.id == "calendar" })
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

    func testNativeMapAndPowerRoutesKeepOfficialLinksSeparate() {
        let suite = "ServiceDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.pinned.map(\.id), ["classrooms", "directory", "calendar", "library"])
        guard let contact = directory.services.first(where: { $0.id == "directory" }),
              case .directory = contact.route else { return XCTFail("通讯录应使用原生路由") }
        let map = directory.filtered(category: .campus, query: "校园地图")
        XCTAssertEqual(map.map(\.id), ["campusmap"])
        guard let campusMap = map.first, case .campusMap = campusMap.route else {
            return XCTFail("地图应使用原生路由")
        }
        let power = directory.filtered(category: .life, query: "唐岛湾电量")
        XCTAssertEqual(power.map(\.id), ["power"])
        guard let tangdaowan = power.first, case .power(let portal) = tangdaowan.route else {
            return XCTFail("唐岛湾电量应先打开记录页面")
        }
        XCTAssertEqual(portal.absoluteString, "http://dfcz.upc.edu.cn/ShiYou/Default.aspx")
        XCTAssertFalse(directory.filtered(category: .official, query: "").contains { ["power", "campusmap"].contains($0.id) })
        guard let guzhenkou = directory.services.first(where: { $0.id == "gzkpower" }),
              case .web(let powerURL) = guzhenkou.route else {
            return XCTFail("古镇口电费应打开官网")
        }
        XCTAssertEqual(powerURL.absoluteString, "https://gzkdf.upc.edu.cn/acmswx/index.aspx")
        guard let campusCard = directory.services.first(where: { $0.id == "campuscard" }),
              case .cardHistory(let cardURL) = campusCard.route else {
            return XCTFail("校园卡应打开本人流水页")
        }
        XCTAssertEqual(cardURL.absoluteString, "https://mb-xyk.upc.edu.cn/berserker-auth/cas/redirect/wislearn?targetUrl=https%3A%2F%2Fmb-xyk.upc.edu.cn%2Fplat%2F%3Fname%3DloginTransit")
    }

    func testPublicEntryURLsAndVenueGuidesMatchOriginalBytes() throws {
        let directory = ServiceDirectory()
        let expected: [(String, String)] = [
            ("calendar", "https://jwc.upc.edu.cn/603/list.htm"),
            ("scores", "https://app.upc.edu.cn/site/score/index"),
            ("digital", "https://i.upc.edu.cn/"),
            ("jwc", "https://jwc.upc.edu.cn/"),
            ("schools", "https://www.upc.edu.cn/jxkydw.htm"),
            ("gzkpower", "https://gzkdf.upc.edu.cn/acmswx/index.aspx"),
            ("timetableweb", "https://app.upc.edu.cn/site/weekschedule/index"),
            ("classroomweb", "https://app.upc.edu.cn/freeclass/wap/default/all"),
            ("zhidao", "https://passport.zhihuishu.com/login"),
            ("weizhen", "https://upcwzedu.zhihuishu.com/"),
            ("yuketang", "https://www.yuketang.cn/web"),
            ("ketangpai", "https://www.ketangpai.com/"),
            ("cloud", "https://learn.upc.edu.cn/meol/index.do"),
            ("vpn", "https://appnic.upc.edu.cn/_s457/2026/0107/c25391a278495/page.psp"),
        ]
        for (id, address) in expected {
            let service = try XCTUnwrap(directory.services.first { $0.id == id })
            guard case .web(let url) = service.route else { return XCTFail("Missing web route: \(id)") }
            XCTAssertEqual(Array(url.absoluteString.utf8), Array(address.utf8), id)
        }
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
        for (branch, address) in [
            (LibraryBranch.tangdaowan, "https://libspace.upc.edu.cn/libseat/"),
            (LibraryBranch.guzhenkouEast, "https://office.chaoxing.com/front/third/apps/seat/index?fidEnc=e32f8fbde51f9dba&mappId=4197453"),
            (LibraryBranch.qiushi, "https://office.chaoxing.com/front/third/apps/seatengine/index?fidEnc=e32f8fbde51f9dba&mappId=20853788&seatId=4258")
        ] {
            XCTAssertEqual(Array(branch.reservationURL.absoluteString.utf8), Array(address.utf8))
        }
        XCTAssertEqual(Array(CampusMapView.copyrightURL.absoluteString.utf8), Array("https://www.openstreetmap.org/copyright".utf8))
    }

}
