import XCTest
@testable import UPCPocket

@MainActor
final class HomePersonalizationTests: XCTestCase {
    func testModuleOrderNormalizationAndPersistence() {
        let suite = "HomePersonalizationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let parsed = HomeModuleID.parseStoredOrder("favorites,unknown,favorites,today")
        XCTAssertEqual(parsed, [.favorites, .today, .campusOverview, .teachingWeek])
        XCTAssertEqual(HomeModuleID.parseStoredOrder(nil), HomeModuleID.defaultOrder)

        let model = HomePreferencesModel(defaults: defaults)
        XCTAssertTrue(model.heroBannerEnabled)
        XCTAssertTrue(model.mottoEnabled)
        XCTAssertEqual(model.mottoMode, .randomPoem)
        XCTAssertEqual(model.moduleOrder, HomeModuleID.defaultOrder)
        XCTAssertTrue(model.moduleReorderEnabled)

        model.heroBannerEnabled = false
        model.mottoMode = .custom
        model.customMotto = "  行到水穷处，坐看云起时。  "
        model.setModuleVisible(.favorites, visible: false)
        model.moveModule(.teachingWeek, offset: -1)
        model.reorderModule(dragged: .campusOverview, before: .today)

        let restored = HomePreferencesModel(defaults: defaults)
        XCTAssertFalse(restored.heroBannerEnabled)
        XCTAssertEqual(restored.mottoMode, .custom)
        XCTAssertEqual(restored.customMotto, "行到水穷处，坐看云起时。")
        XCTAssertFalse(restored.isModuleVisible(.favorites))
        XCTAssertEqual(restored.moduleOrder.first, .campusOverview)
        XCTAssertFalse(restored.visibleModules.contains(.favorites))

        restored.resetModuleLayout()
        XCTAssertEqual(restored.moduleOrder, HomeModuleID.defaultOrder)
        XCTAssertEqual(restored.visibleModules, HomeModuleID.defaultOrder)
    }

    func testMottoSanitizationAndResolution() {
        let longText = String(repeating: "学", count: 80)
        XCTAssertEqual(HomeMottoHelper.sanitizeDraft(longText).count, HomeMottoHelper.maxLength)
        XCTAssertEqual(HomeMottoHelper.normalize("  第一行\r\n第二行  "), "第一行 第二行")

        XCTAssertNil(HomeMottoHelper.resolve(enabled: false, mode: .randomPoem, customMotto: "", randomPoem: "诗句"))
        XCTAssertEqual(
            HomeMottoHelper.resolve(enabled: true, mode: .randomPoem, customMotto: "自定义", randomPoem: "春风又绿江南岸"),
            "春风又绿江南岸"
        )
        XCTAssertNil(HomeMottoHelper.resolve(enabled: true, mode: .custom, customMotto: "   \n  ", randomPoem: "诗句"))
        XCTAssertEqual(
            HomeMottoHelper.resolve(enabled: true, mode: .custom, customMotto: " 知行合一 ", randomPoem: "诗句"),
            "知行合一"
        )
    }

    func testFestivalPoemsLunarAndSolar() {
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-01-01").contains(.newYearDay))
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-02-16").contains(.chuxi))
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-02-17").contains(.springFestival))
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-04-05").contains(.qingming))
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-10-01").contains(.nationalDay))
        XCTAssertTrue(HomeHeroPoems.festivals(forDay: "2026-12-22").contains(.winterSolstice))

        let poem0 = HomeHeroPoems.selectPoem(forDay: "2026-02-17", period: .morning, seed: 0)
        let poem1 = HomeHeroPoems.selectPoem(forDay: "2026-02-17", period: .morning, seed: 1)
        XCTAssertTrue(HomeHeroFestival.springFestival.poems.contains(poem0))
        XCTAssertTrue(HomeHeroFestival.springFestival.poems.contains(poem1))
        XCTAssertNotEqual(poem0, poem1)

        let regularPoem = HomeHeroPoems.selectPoem(forDay: "2026-03-10", period: .night, seed: 2)
        XCTAssertFalse(regularPoem.isEmpty)
    }

    func testExpandedPoemsAndFestivalPriorityAcrossAllPeriods() {
        XCTAssertEqual(HomeHeroPoems.generalPoems.count, 73)
        XCTAssertTrue(HomeHeroPoems.generalPoems.contains("不经一番寒彻骨，怎得梅花扑鼻香。"))
        let regular = Set((0..<200).map { HomeHeroPoems.selectPoem(forDay: "2026-03-10", period: .morning, seed: $0) })
        XCTAssertTrue(regular.contains("春眠不觉晓，处处闻啼鸟。"))
        XCTAssertGreaterThan(regular.count, 140)
        for period in [HomeDayPeriod.morning, .noon, .afternoon, .night] {
            let choices = Set((0..<20).map { HomeHeroPoems.selectPoem(forDay: "2026-02-17", period: period, seed: $0) })
            XCTAssertEqual(choices, Set(HomeHeroFestival.springFestival.poems))
        }
    }

    func testLegacyAnniversaryDefaultsAndTextSizePersists() throws {
        let suite = "HomeAnniversaryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = Data(#"{"title":"入学","day":"2023-09-01","mode":"countUp","visible":true}"#.utf8)
        defaults.set(legacy, forKey: "home.anniversary.json")
        let model = HomePreferencesModel(defaults: defaults)
        XCTAssertEqual(model.anniversary.textSize, .standard)
        model.anniversary.textSize = .large
        let restored = HomePreferencesModel(defaults: defaults)
        XCTAssertEqual(restored.anniversary.textSize, .large)
        XCTAssertEqual(restored.anniversary.title, "入学")
        XCTAssertEqual(restored.anniversary.mode, .countUp)
        XCTAssertTrue(restored.anniversary.visible)
    }

    func testAnniversaryCountdownAndCountup() {
        let hidden = HomeAnniversarySettings(title: "毕业季", day: "2026-06-20", mode: .countDown, visible: false)
        XCTAssertNil(HomeAnniversaryCalculator.line(settings: hidden, todayDay: "2026-06-01"))

        let blankTitle = HomeAnniversarySettings(title: "   ", day: "2026-06-20", mode: .countDown, visible: true)
        XCTAssertNil(HomeAnniversaryCalculator.line(settings: blankTitle, todayDay: "2026-06-01"))

        let futureDown = HomeAnniversarySettings(title: "期末周", day: "2026-06-15", mode: .countDown, visible: true)
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: futureDown, todayDay: "2026-06-10"),
            HomeAnniversaryLine(title: "期末周", countText: "还有 5 天")
        )
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: futureDown, todayDay: "2026-06-15"),
            HomeAnniversaryLine(title: "期末周", countText: "就是今天")
        )
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: futureDown, todayDay: "2026-06-18"),
            HomeAnniversaryLine(title: "期末周", countText: "已过 3 天")
        )

        let countUp = HomeAnniversarySettings(title: "入学日", day: "2024-09-01", mode: .countUp, visible: true)
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: countUp, todayDay: "2024-08-29"),
            HomeAnniversaryLine(title: "入学日", countText: "还有 3 天开始")
        )
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: countUp, todayDay: "2024-09-01"),
            HomeAnniversaryLine(title: "入学日", countText: "第 1 天")
        )
        XCTAssertEqual(
            HomeAnniversaryCalculator.line(settings: countUp, todayDay: "2024-09-04"),
            HomeAnniversaryLine(title: "入学日", countText: "第 4 天")
        )
    }
}
