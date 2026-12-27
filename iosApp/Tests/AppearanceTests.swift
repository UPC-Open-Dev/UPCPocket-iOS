import XCTest
@testable import UPCPocket

@MainActor
final class AppearanceTests: XCTestCase {
    func testPersistenceAndDefaults() {
        let suite = "AppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppearanceModel(defaults: defaults)
        XCTAssertEqual(model.mode, .system)
        XCTAssertEqual(model.surface, .glass)
        XCTAssertEqual(model.accent, .blue)
        XCTAssertEqual(model.palette, .classic)
        XCTAssertEqual(model.fontFamily, .serif)
        XCTAssertEqual(model.textSize, .system)
        model.mode = .dark
        model.surface = .solid
        model.accent = .purple
        model.palette = .ocean
        model.fontFamily = .system
        model.textSize = .larger
        let restored = AppearanceModel(defaults: defaults)
        XCTAssertEqual(restored.mode, .dark)
        XCTAssertEqual(restored.surface, .solid)
        XCTAssertEqual(restored.accent, .purple)
        XCTAssertEqual(restored.palette, .ocean)
        XCTAssertEqual(restored.fontFamily, .system)
        XCTAssertEqual(restored.textSize, .larger)
        XCTAssertEqual(AppearanceFontFamily.serif.fontDesign, .serif)
        XCTAssertEqual(AppearanceFontFamily.system.fontDesign, .default)
        XCTAssertEqual(AppearanceFontFamily.serif.title, "衬线")
        XCTAssertEqual(AppearanceFontFamily.system.title, "系统")
    }

    func testUPCBlueSeedAndExistingAccentKeys() {
        let suite = "AppearanceAccentTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyKeys = ["blue", "teal", "purple", "rose", "green", "amber", "graphite", "custom"]
        for key in legacyKeys {
            defaults.set(key, forKey: "appearance.accent")
            XCTAssertEqual(AppearanceModel(defaults: defaults).accent.rawValue, key)
        }
        let model = AppearanceModel(defaults: defaults)
        model.accent = .upcBlue
        XCTAssertEqual(AppearanceModel(defaults: defaults).accent, .upcBlue)
        XCTAssertEqual(AppearanceAccent.upcBlue.title, "石油大学蓝")
        XCTAssertEqual(AppearanceAccent.upcBlueSeed, "#133F62")
    }

    func testInvalidValuesFallBackSafely() {
        let suite = "AppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in ["mode", "surface", "accent", "palette", "fontFamily", "textSize"] {
            defaults.set("invalid", forKey: "appearance.\(key)")
        }
        let model = AppearanceModel(defaults: defaults)
        XCTAssertEqual(model.mode, .system)
        XCTAssertEqual(model.surface, .glass)
        XCTAssertEqual(model.accent, .blue)
        XCTAssertEqual(model.palette, .classic)
        XCTAssertEqual(model.fontFamily, .serif)
        XCTAssertEqual(model.textSize, .system)
    }

    func testTextSizeRespectsAccessibility() {
        XCTAssertEqual(AppearanceTextSize.smaller.resolve(.large), .medium)
        XCTAssertEqual(AppearanceTextSize.larger.resolve(.large), .xLarge)
        XCTAssertEqual(AppearanceTextSize.smaller.resolve(.accessibility3), .accessibility3)
        XCTAssertEqual(AppearanceTextSize.system.resolve(.accessibility5), .accessibility5)
    }

    func testTransparencyHonorsAccessibility() {
        XCTAssertTrue(AppearanceSurface.glass.usesTransparency(reduceTransparency: false))
        XCTAssertFalse(AppearanceSurface.glass.usesTransparency(reduceTransparency: true))
        XCTAssertFalse(AppearanceSurface.solid.usesTransparency(reduceTransparency: false))
        XCTAssertFalse(AppearanceSurface.solid.usesTransparency(reduceTransparency: true))
    }

    func testEachCoursePaletteSupportsTheStableHashRange() {
        for palette in AppearancePalette.allCases {
            XCTAssertEqual(palette.colors.count, CoursePalette.colorCount)
        }
    }
}
