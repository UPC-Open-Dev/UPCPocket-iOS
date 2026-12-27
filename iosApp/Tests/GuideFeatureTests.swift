import UIKit
import XCTest
@testable import UPCPocket

final class GuideFeatureTests: XCTestCase {
    private func resolve(
        stored: GuideStoredState? = GuideStoredState(onboardingCompleted: false, lastSeenGuideRelease: "", hasLegacyStoredPrefs: false),
        accountHasSavedCredentials: Bool = false,
        currentReleaseId: String = "2.2.4",
        hasWhatsNewItems: Bool = true,
        homePageSettled: Bool = true,
        pendingDeepLink: Bool = false,
        blockingOverlayVisible: Bool = false,
        alreadyEvaluatedThisSession: Bool = false,
        suppressedByEnvironment: Bool = false
    ) -> AutoGuidePrompt {
        GuidePolicy.resolveAutoPrompt(
            stored: stored,
            accountHasSavedCredentials: accountHasSavedCredentials,
            currentReleaseId: currentReleaseId,
            hasWhatsNewItems: hasWhatsNewItems,
            homePageSettled: homePageSettled,
            pendingDeepLink: pendingDeepLink,
            blockingOverlayVisible: blockingOverlayVisible,
            alreadyEvaluatedThisSession: alreadyEvaluatedThisSession,
            suppressedByEnvironment: suppressedByEnvironment
        )
    }

    func testFreshInstallShowsOnboarding() {
        XCTAssertEqual(resolve(), .onboarding)
    }

    func testLegacyInstallSignalsSkipOnboardingAndShowWhatsNew() {
        XCTAssertEqual(
            resolve(stored: GuideStoredState(onboardingCompleted: false, lastSeenGuideRelease: "", hasLegacyStoredPrefs: true)),
            .whatsNew
        )
        XCTAssertEqual(
            resolve(accountHasSavedCredentials: true),
            .whatsNew
        )
    }

    func testSameSemanticReleaseDoesNotRepeatPrompt() {
        let seen = GuideStoredState(onboardingCompleted: true, lastSeenGuideRelease: "2.2.4", hasLegacyStoredPrefs: false)
        XCTAssertEqual(resolve(stored: seen, currentReleaseId: "2.2.4"), .none)
        XCTAssertEqual(resolve(stored: seen, currentReleaseId: "2.2.5"), .whatsNew)
    }

    func testDeepLinksAndOverlaysSuppressAutomaticGuide() {
        XCTAssertEqual(resolve(stored: nil), .none)
        XCTAssertEqual(resolve(pendingDeepLink: true), .none)
        XCTAssertEqual(resolve(blockingOverlayVisible: true), .none)
        XCTAssertEqual(resolve(alreadyEvaluatedThisSession: true), .none)
        XCTAssertEqual(resolve(homePageSettled: false), .none)
        XCTAssertEqual(resolve(suppressedByEnvironment: true), .none)
    }

    func testShouldSilentlySyncGuideStateForExistingUserWithoutHighlights() {
        let legacy = GuideStoredState(onboardingCompleted: false, lastSeenGuideRelease: "", hasLegacyStoredPrefs: true)
        XCTAssertTrue(GuidePolicy.shouldSilentlySyncGuideState(
            stored: legacy,
            accountHasSavedCredentials: false,
            currentReleaseId: "2.2.4",
            hasWhatsNewItems: false
        ))
        XCTAssertFalse(GuidePolicy.shouldSilentlySyncGuideState(
            stored: legacy,
            accountHasSavedCredentials: false,
            currentReleaseId: "2.2.4",
            hasWhatsNewItems: true
        ))
        let fresh = GuideStoredState(onboardingCompleted: false, lastSeenGuideRelease: "", hasLegacyStoredPrefs: false)
        XCTAssertFalse(GuidePolicy.shouldSilentlySyncGuideState(
            stored: fresh,
            accountHasSavedCredentials: false,
            currentReleaseId: "2.2.4",
            hasWhatsNewItems: false
        ))
    }

    @MainActor
    func testGuidePreferencesStorePersistsCompletionAndDetectsLegacyPrefs() throws {
        let freshSuite = "GuideFeatureTests.fresh.\(UUID().uuidString)"
        let freshDefaults = try XCTUnwrap(UserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }

        let freshStore = GuidePreferencesStore(defaults: freshDefaults)
        XCTAssertFalse(freshStore.onboardingCompleted)
        XCTAssertEqual(freshStore.lastSeenGuideRelease, "")
        XCTAssertFalse(freshStore.hasLegacyStoredPrefs)

        freshStore.completeOnboarding(releaseId: "2.2.4")
        XCTAssertTrue(freshStore.onboardingCompleted)
        XCTAssertEqual(freshStore.lastSeenGuideRelease, "2.2.4")

        let reloaded = GuidePreferencesStore(defaults: freshDefaults)
        XCTAssertTrue(reloaded.onboardingCompleted)
        XCTAssertEqual(reloaded.lastSeenGuideRelease, "2.2.4")

        let legacySuite = "GuideFeatureTests.legacy.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuite))
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        legacyDefaults.set("guzhenkou", forKey: "preferredCampus")

        let legacyStore = GuidePreferencesStore(defaults: legacyDefaults)
        XCTAssertTrue(legacyStore.hasLegacyStoredPrefs)
        XCTAssertFalse(legacyStore.onboardingCompleted)
        legacyStore.markReleaseSeen(releaseId: "2.2.4")
        XCTAssertTrue(legacyStore.onboardingCompleted)
        XCTAssertEqual(legacyStore.lastSeenGuideRelease, "2.2.4")
    }

    func testFilterGuideCategoriesHandlesCategoryAndKeywordSearch() {
        let categories = [
            GuideCategory(
                id: "a",
                title: "快速上手",
                subtitle: "安装与设置",
                icon: "graduationcap.fill",
                entries: [
                    GuideEntry(
                        id: "e1",
                        title: "保存学校账号",
                        summary: "加密保存在本机",
                        steps: ["进入设置输入账号"],
                        keywords: "验证码 登录"
                    ),
                ]
            ),
            GuideCategory(
                id: "b",
                title: "实用工具",
                subtitle: "通讯录与平面图",
                icon: "building.2",
                entries: [
                    GuideEntry(
                        id: "e2",
                        title: "古镇口教学楼平面图",
                        summary: "离线楼层图",
                        steps: ["输入完整房号"],
                        keywords: "惟实楼 C2"
                    ),
                ]
            ),
        ]

        XCTAssertEqual(GuideFilter.filterCategories(categories, selectedCategoryID: nil, query: "").count, 2)
        XCTAssertEqual(GuideFilter.filterCategories(categories, selectedCategoryID: "b", query: "").map(\.id), ["b"])
        XCTAssertEqual(
            GuideFilter.filterCategories(categories, selectedCategoryID: nil, query: "验证码")
                .flatMap(\.entries).map(\.id),
            ["e1"]
        )
        XCTAssertTrue(GuideFilter.filterCategories(categories, selectedCategoryID: nil, query: "不存在的关键词").isEmpty)
    }

    func testGuideEditionContentIsCompleteIncludesLostFoundAndExcludesCampusAssistant() {
        let release = GuideEdition.currentRelease
        XCTAssertFalse(release.releaseId.isEmpty)
        XCTAssertFalse(release.highlights.isEmpty)
        XCTAssertFalse(GuideEdition.onboardingWelcomeHighlights.isEmpty)
        XCTAssertFalse(GuideEdition.manualCategories.isEmpty)

        XCTAssertEqual(Set(release.highlights.map(\.id)).count, release.highlights.count)
        XCTAssertEqual(Set(GuideEdition.onboardingWelcomeHighlights.map(\.id)).count, GuideEdition.onboardingWelcomeHighlights.count)
        XCTAssertEqual(Set(GuideEdition.manualCategories.map(\.id)).count, GuideEdition.manualCategories.count)

        var allText: [String] = [
            release.headline, release.subtitle,
            GuideEdition.onboardingReadySummary, GuideEdition.onboardingAccountHint,
        ]
        var allSymbols: [String] = []

        for highlight in release.highlights {
            allText += [highlight.title, highlight.summary, highlight.action?.label ?? ""]
            allSymbols.append(highlight.icon)
        }
        for point in GuideEdition.onboardingWelcomeHighlights {
            allText += [point.title, point.subtitle]
            allSymbols.append(point.icon)
        }
        for category in GuideEdition.manualCategories {
            XCTAssertFalse(category.entries.isEmpty, "Category \(category.id) should have entries")
            XCTAssertEqual(Set(category.entries.map(\.id)).count, category.entries.count)
            allText += [category.title, category.subtitle]
            allSymbols.append(category.icon)
            for entry in category.entries {
                XCTAssertFalse(entry.steps.isEmpty, "Entry \(entry.id) should have steps")
                allText += [entry.title, entry.summary, entry.note ?? "", entry.keywords, entry.action?.label ?? ""]
                allText += entry.steps
            }
        }

        for symbol in Set(allSymbols) {
            XCTAssertNotNil(UIImage(systemName: symbol), "Invalid SF Symbol: \(symbol)")
        }

        let forbidden = ["小石子"]
        for word in forbidden {
            XCTAssertFalse(
                allText.contains { $0.contains(word) },
                "GuideEdition copy must not include excluded feature: \(word)"
            )
        }
        XCTAssertTrue(
            release.highlights.contains { $0.id == "lost_found" && $0.title.contains("失物招领") },
            "GuideEdition release highlights should include 失物招领"
        )
        XCTAssertTrue(
            release.highlights.contains { $0.id == "dining" && $0.title.contains("食堂") },
            "GuideEdition release highlights should include 食堂评价"
        )
        XCTAssertTrue(
            release.highlights.contains { $0.id == "course_eval" && $0.title.contains("课程评价") },
            "GuideEdition release highlights should include 课程评价"
        )
        let manualEntries = GuideEdition.manualCategories.flatMap(\.entries)
        XCTAssertTrue(
            manualEntries.contains { $0.id == "lost_found" && $0.title == "失物招领" },
            "GuideEdition manual should include 失物招领"
        )
        XCTAssertTrue(
            manualEntries.contains { $0.id == "dining" && $0.action?.target == .dining },
            "GuideEdition manual should include 食堂评价"
        )
        XCTAssertTrue(
            manualEntries.contains { $0.id == "course_eval" && $0.action?.target == .courseEval },
            "GuideEdition manual should include 课程评价"
        )
    }
}
