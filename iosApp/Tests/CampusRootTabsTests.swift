import SwiftUI
import UIKit
import XCTest
@testable import UPCPocket

@MainActor
final class CampusRootTabsTests: XCTestCase {
    func testOnlyVisitedTabsAreMountedAndDetailsDeactivateAllRoots() {
        let suite = "CampusRootTabsTests.visited.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for first in CampusDestination.allCases {
            let tabs = CampusRootTabs(initial: first, defaults: defaults)
            XCTAssertEqual(tabs.destinations, [.home, .timetable, .services, .dining, .focus])
            XCTAssertEqual(tabs.visited, [first])
            for next in CampusDestination.allCases + [first, .services, .home] {
                tabs.select(next)
                XCTAssertEqual(tabs.visited.filter { tabs.isActive($0, atRoot: true) }, [next])
                XCTAssertFalse(tabs.visited.contains { tabs.isActive($0, atRoot: false) })
            }
            XCTAssertEqual(tabs.visited, [first] + CampusDestination.allCases.filter { $0 != first })
        }
    }

    func testRetainedScrollViewsKeepOffsetsAndHandOffStatusBarTaps() async throws {
        let tabs = CampusRootTabs()
        var builds = 0
        func countBuild() { builds += 1 }
        func pages(atRoot: Bool = true) -> some View {
            ZStack {
                CampusTabPages(tabs: tabs, atRoot: atRoot) { item in
                    let _ = countBuild()
                    PageScroll(isRootTab: true) {
                        Text(item.title).frame(height: 3000)
                    }
                }
            }
        }
        let host = UIHostingController(rootView: pages())
        let window = show(host)
        defer { window.isHidden = true }
        func scrolls(_ view: UIView) -> [UIScrollView] {
            if let scroll = view as? UIScrollView { return [scroll] }
            return view.subviews.flatMap(scrolls)
        }
        func current() -> [UIScrollView] {
            host.view.layoutIfNeeded()
            return scrolls(host.view).filter(\.scrollsToTop)
        }
        XCTAssertEqual(current().count, 1)
        let home = try XCTUnwrap(current().first)
        home.contentOffset.y = 240
        func select(_ next: CampusDestination) async throws {
            let previous = try XCTUnwrap(current().first)
            tabs.select(next)
            for _ in 0..<100 {
                if current().count == 1 && !previous.scrollsToTop { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTFail("Scroll handoff failed for \(next)")
        }
        for next in [CampusDestination.services, .focus, .timetable] {
            try await select(next)
            XCTAssertFalse(home.scrollsToTop)
            XCTAssertTrue(home.accessibilityElementsHidden)
            XCTAssertFalse(try XCTUnwrap(current().first).accessibilityElementsHidden)
        }
        XCTAssertEqual(scrolls(host.view).count, 4)
        let firstVisitBuilds = builds
        for next in [CampusDestination.home, .services, .focus, .timetable] {
            try await select(next)
        }
        XCTAssertEqual(builds, firstVisitBuilds)
        let timetable = try XCTUnwrap(current().first)
        host.rootView = pages(atRoot: false)
        XCTAssertTrue(current().isEmpty)
        XCTAssertTrue(timetable.accessibilityElementsHidden)
        XCTAssertFalse(timetable.isHidden)
        tabs.select(.home)
        host.rootView = pages()
        XCTAssertTrue(current().first === home)
        XCTAssertFalse(home.accessibilityElementsHidden)
        XCTAssertFalse(home.isHidden)
        XCTAssertEqual(home.contentOffset.y, 240, accuracy: 1)
    }

    func testInactiveFocusDoesNotTickAndReconcilesExpiredDeadlineOnceOnReturn() async throws {
        let model = LocalPlanner(defaults: UserDefaults(suiteName: "Tabs.\(UUID())")!)
        let start = Date.now.addingTimeInterval(-61)
        model.start(phase: .work, minutes: 1, now: start)
        var updates = 0
        func timer(active: Bool) -> some View {
            FocusTabTimer(model: model) { date in
                updates += 1
                return Text(date.description)
            }
            .environment(\.scenePhase, .active)
            .environment(\.isTabActive, active)
        }
        let host = UIHostingController(rootView: timer(active: false))
        let window = show(host)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))
        let baseline = updates
        XCTAssertGreaterThan(baseline, 0)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(updates, baseline)
        XCTAssertNotNil(model.timer)
        XCTAssertTrue(model.records.isEmpty)
        for active in [true, false, true] {
            host.rootView = timer(active: active)
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertNil(model.timer)
            XCTAssertEqual(model.records.count, 1)
            XCTAssertEqual(model.records.first?.finishedAt, start.addingTimeInterval(60))
        }
    }

    private func show(_ host: UIViewController) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        return window
    }

    private func makeTestEnvironment() -> (
        defaults: UserDefaults,
        appearance: AppearanceModel,
        homePreferences: HomePreferencesModel,
        diagnostics: DiagnosticSettingsModel,
        account: SchoolAccountModel
    ) {
        let suite = "CampusRootTabsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CampusRootTabsTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        return (
            defaults,
            AppearanceModel(defaults: defaults),
            HomePreferencesModel(defaults: defaults),
            DiagnosticSettingsModel(defaults: defaults, rootDirectory: dir, exportDirectory: dir),
            SchoolAccountModel(vault: StubRootAccountVault())
        )
    }

    func testTabPagerControllerMountsLazilyDrivesLiveProgressAndDoesNotRebuildPages() async throws {
        let env = makeTestEnvironment()
        let tabs = CampusRootTabs()
        let router = CampusRouter()
        let chrome = CampusTabChromeState()
        var builds: [CampusDestination: Int] = [:]
        var selectedEvents: [CampusDestination] = []

        let controller = CampusTabPagerController(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: env.appearance,
            homePreferences: env.homePreferences,
            diagnostics: env.diagnostics,
            toastCenter: PocketToastCenter(),
            schoolAccount: env.account,
            onSelect: { target in
                selectedEvents.append(target)
                tabs.select(target)
            },
            screen: { item in
                PagerCountProbeView(id: item) {
                    builds[item, default: 0] += 1
                }
            }
        )

        let window = show(controller)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(50))
        controller.view.layoutIfNeeded()

        XCTAssertEqual(controller.mountedDestinations, [.home])
        XCTAssertEqual(builds[.home], 1)
        XCTAssertNil(builds[.timetable])

        controller.scrollViewWillBeginDragging(controller.pagingScrollView)
        XCTAssertTrue(controller.isUserInteracting)
        XCTAssertTrue(chrome.isInteractivePaging)
        XCTAssertEqual(controller.mountedDestinations, [.home, .timetable])

        // Rubber-band left overshoot on page 0
        controller.pagingScrollView.contentOffset = CGPoint(x: -40, y: 0)
        controller.scrollViewDidScroll(controller.pagingScrollView)
        XCTAssertEqual(try XCTUnwrap(chrome.liveProgress), (-40.0 / 393.0) * 0.25, accuracy: 0.001)

        // Interactive progress past midpoint
        controller.pagingScrollView.contentOffset = CGPoint(x: 240, y: 0)
        controller.scrollViewDidScroll(controller.pagingScrollView)
        XCTAssertEqual(try XCTUnwrap(chrome.liveProgress), 240.0 / 393.0, accuracy: 0.001)

        controller.pagingScrollView.contentOffset = CGPoint(x: 393, y: 0)
        controller.scrollViewDidScroll(controller.pagingScrollView)
        controller.scrollViewDidEndDecelerating(controller.pagingScrollView)
        controller.update(userInterfaceStyle: .unspecified)
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(selectedEvents, [.timetable])
        XCTAssertEqual(tabs.selection, .timetable)
        XCTAssertFalse(controller.isUserInteracting)
        XCTAssertFalse(chrome.isInteractivePaging)
        XCTAssertNil(chrome.liveProgress)
        XCTAssertEqual(builds[.home], 1)
        XCTAssertEqual(builds[.timetable], 1)
    }

    func testRouterServicesFilterAndChromeMutationsDoNotRebuildRootTabs() async throws {
        let env = makeTestEnvironment()
        let tabs = CampusRootTabs()
        let router = CampusRouter()
        let chrome = CampusTabChromeState()
        let filter = ServicesFilterState()

        var homeBuilds = 0
        var servicesWrapperBuilds = 0
        var servicesInnerBuilds = 0

        let root = CampusTabPager(
            tabs: tabs,
            router: router,
            chrome: chrome,
            onSelect: { tabs.select($0) },
            screen: { item in
                switch item {
                case .home:
                    PagerCountProbeView(id: item) { homeBuilds += 1 }
                case .services:
                    PagerServicesDecouplingProbe(
                        filter: filter,
                        onWrapperBuild: { servicesWrapperBuilds += 1 },
                        onInnerBuild: { servicesInnerBuilds += 1 }
                    )
                default:
                    PagerCountProbeView(id: item) {}
                }
            }
        )
        .environment(\.appearance, env.appearance)
        .environment(\.homePreferences, env.homePreferences)
        .environment(\.diagnostics, env.diagnostics)
        .environment(env.account)

        let host = UIHostingController(rootView: root)
        let window = show(host)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(50))

        tabs.select(.services)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(servicesWrapperBuilds, 1)
        XCTAssertEqual(servicesInnerBuilds, 1)

        homeBuilds = 0
        servicesWrapperBuilds = 0
        servicesInnerBuilds = 0

        filter.query = "课表"
        filter.category = .study
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertGreaterThan(servicesInnerBuilds, 0)
        XCTAssertEqual(servicesWrapperBuilds, 0)
        XCTAssertEqual(homeBuilds, 0)

        router.push(.grades)
        try await Task.sleep(for: .milliseconds(50))
        router.popToRoot()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(servicesWrapperBuilds, 0)
        XCTAssertEqual(homeBuilds, 0)

        chrome.liveProgress = 1.4
        try await Task.sleep(for: .milliseconds(50))
        chrome.liveProgress = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(servicesWrapperBuilds, 0)
        XCTAssertEqual(homeBuilds, 0)
    }

    func testTabPagerLocksResizeAccessibilityAndPanGate() async throws {
        let env = makeTestEnvironment()
        let tabs = CampusRootTabs(defaults: env.defaults)
        let router = CampusRouter()
        let chrome = CampusTabChromeState()

        let controller = CampusTabPagerController(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: env.appearance,
            homePreferences: env.homePreferences,
            diagnostics: env.diagnostics,
            toastCenter: PocketToastCenter(),
            schoolAccount: env.account,
            onSelect: { tabs.select($0) },
            screen: { item in Text(item.rawValue) }
        )

        let window = show(controller)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(50))
        controller.view.layoutIfNeeded()

        XCTAssertTrue(controller.pagingScrollView.isScrollEnabled)

        tabs.setPagingLocked(true, reason: "services.search")
        controller.update()
        XCTAssertFalse(controller.pagingScrollView.isScrollEnabled)

        tabs.setPagingLocked(true, reason: "home.reorder")
        tabs.setPagingLocked(false, reason: "services.search")
        controller.update()
        XCTAssertFalse(controller.pagingScrollView.isScrollEnabled)

        tabs.setPagingLocked(false, reason: "home.reorder")
        controller.update()
        XCTAssertTrue(controller.pagingScrollView.isScrollEnabled)

        router.push(.settings)
        controller.update()
        XCTAssertFalse(controller.pagingScrollView.isScrollEnabled)
        router.popToRoot()
        controller.update()
        XCTAssertTrue(controller.pagingScrollView.isScrollEnabled)

        // Pan gate checks: vertical rejection, left-edge guard on page 0, normal horizontal pan
        let gate = try XCTUnwrap(controller.pagingScrollView.canStartHorizontalPan)
        XCTAssertFalse(gate(CGPoint(x: 10, y: 120), CGPoint(x: 200, y: 200)))
        controller.pagingScrollView.contentOffset = .zero
        XCTAssertFalse(gate(CGPoint(x: 200, y: 0), CGPoint(x: 12, y: 200)))
        XCTAssertTrue(gate(CGPoint(x: 200, y: 10), CGPoint(x: 80, y: 200)))

        // External cancellation mid-drag snaps back cleanly
        controller.scrollViewWillBeginDragging(controller.pagingScrollView)
        controller.pagingScrollView.contentOffset = CGPoint(x: 120, y: 0)
        XCTAssertTrue(controller.isUserInteracting)
        chrome.isInteractivePaging = false
        controller.update()
        XCTAssertFalse(controller.isUserInteracting)
        XCTAssertNil(chrome.liveProgress)
        XCTAssertEqual(controller.pagingScrollView.contentOffset.x, 0, accuracy: 0.5)

        // Switching to timetable isolates accessibility & realigns on width resize
        tabs.select(.timetable)
        controller.update()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.mountedDestinations, [.home, .timetable])
        let homeView = try XCTUnwrap(controller.mountedPageView(for: .home))
        let timetableView = try XCTUnwrap(controller.mountedPageView(for: .timetable))
        XCTAssertTrue(homeView.accessibilityElementsHidden)
        XCTAssertFalse(timetableView.accessibilityElementsHidden)

        window.frame = CGRect(x: 0, y: 0, width: 820, height: 1180)
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.pagingScrollView.contentOffset.x, 820, accuracy: 0.5)
        XCTAssertEqual(controller.pagingScrollView.contentSize.width, 820 * 5, accuracy: 0.5)
    }

    func testDiningBottomTabToggleUpdatesDestinationsUnmountsHostAndFallsBackToHome() async throws {
        let env = makeTestEnvironment()
        let tabs = CampusRootTabs(defaults: env.defaults)
        let router = CampusRouter()
        let chrome = CampusTabChromeState()

        let controller = CampusTabPagerController(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: env.appearance,
            homePreferences: env.homePreferences,
            diagnostics: env.diagnostics,
            toastCenter: PocketToastCenter(),
            schoolAccount: env.account,
            onSelect: { tabs.select($0) },
            screen: { item in Text(item.rawValue) }
        )

        let window = show(controller)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(50))
        controller.view.layoutIfNeeded()

        XCTAssertEqual(tabs.destinations, [.home, .timetable, .services, .dining, .focus])
        tabs.select(.dining)
        controller.update()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(tabs.selection, .dining)
        XCTAssertTrue(controller.mountedDestinations.contains(.dining))

        tabs.setDiningBottomTabEnabled(false)
        controller.update()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(tabs.destinations, [.home, .timetable, .services, .focus])
        XCTAssertEqual(tabs.selection, .home)
        XCTAssertFalse(controller.mountedDestinations.contains(.dining))
        XCTAssertFalse(env.defaults.bool(forKey: CampusRootTabs.diningTabDefaultsKey))
        XCTAssertEqual(controller.pagingScrollView.contentSize.width, 393 * 4, accuracy: 1.0)
        XCTAssertEqual(controller.pagingScrollView.contentOffset.x, 0, accuracy: 1.0)

        tabs.setDiningBottomTabEnabled(true)
        controller.update()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(tabs.destinations, [.home, .timetable, .services, .dining, .focus])
        XCTAssertEqual(controller.pagingScrollView.contentSize.width, 393 * 5, accuracy: 1.0)
    }

    func testTabPagerDoesNotDoubleOffsetAppearanceTextSizeAndInspectsSafeAreaInsets() async throws {
        let env = makeTestEnvironment()
        env.appearance.textSize = .larger
        let tabs = CampusRootTabs()
        let router = CampusRouter()
        let chrome = CampusTabChromeState()
        var observedSizes: [CampusDestination: DynamicTypeSize] = [:]

        let root = TextSizeWrapper(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: env.appearance,
            homePreferences: env.homePreferences,
            diagnostics: env.diagnostics,
            account: env.account,
            onRead: { item, size in observedSizes[item] = size }
        )

        let host = UIHostingController(rootView: root)
        let window = show(host)
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(observedSizes[.home], .xLarge)

        tabs.select(.timetable)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(observedSizes[.timetable], .xLarge)

        env.appearance.textSize = .smaller
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(observedSizes[.timetable], .medium)

        func descendantControllers(of root: UIViewController) -> [UIViewController] {
            root.children + root.children.flatMap { descendantControllers(of: $0) }
        }
        func findPager(in view: UIView) -> CampusPagingScrollView? {
            if let pager = view as? CampusPagingScrollView { return pager }
            for subview in view.subviews {
                if let found = findPager(in: subview) { return found }
            }
            return nil
        }
        let pager = try XCTUnwrap(findPager(in: host.view))
        let pageControllers = descendantControllers(of: host)
            .filter { $0.viewIfLoaded?.superview === pager }
            .sorted { $0.view.frame.minX < $1.view.frame.minX }
        XCTAssertEqual(
            pageControllers.count,
            2,
            "Unexpected page controllers; subviews=\(pager.subviews.map { "\(type(of: $0))@\($0.frame)" })"
        )
        guard pageControllers.count == 2 else { return }
        let page0 = try XCTUnwrap(pageControllers[0].view)
        let page1 = try XCTUnwrap(pageControllers[1].view)
        // Verify offscreen page 0 and active page 1 receive the same top safe area inset
        XCTAssertEqual(page0.safeAreaInsets.top, page1.safeAreaInsets.top, accuracy: 0.5)
        XCTAssertEqual(page1.safeAreaInsets.top, window.safeAreaInsets.top, accuracy: 0.5)
    }
}

private struct TextSizeWrapper: View {
    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let appearance: AppearanceModel
    let homePreferences: HomePreferencesModel
    let diagnostics: DiagnosticSettingsModel
    let account: SchoolAccountModel
    let onRead: (CampusDestination, DynamicTypeSize) -> Void

    var body: some View {
        CampusTabPager(
            tabs: tabs,
            router: router,
            chrome: chrome,
            onSelect: { tabs.select($0) },
            screen: { item in
                DynamicTypeProbeView { size in
                    onRead(item, size)
                }
            }
        )
        .environment(\.appearance, appearance)
        .environment(\.homePreferences, homePreferences)
        .environment(\.diagnostics, diagnostics)
        .environment(account)
        .modifier(AppearanceTextSizeModifier(preference: appearance.textSize))
        .environment(\.dynamicTypeSize, .large)
    }
}

private struct PagerCountProbeView: View {
    let id: CampusDestination
    let onBuild: () -> Void

    var body: some View {
        let _ = onBuild()
        Color.clear
    }
}

private struct PagerServicesDecouplingProbe: View {
    let filter: ServicesFilterState
    let onWrapperBuild: () -> Void
    let onInnerBuild: () -> Void

    var body: some View {
        let _ = onWrapperBuild()
        Inner(filter: filter, onInnerBuild: onInnerBuild)
    }

    private struct Inner: View {
        let filter: ServicesFilterState
        let onInnerBuild: () -> Void

        var body: some View {
            let _ = onInnerBuild()
            Text("\(filter.category.rawValue)-\(filter.query)")
        }
    }
}

private struct DynamicTypeProbeView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onRead: (DynamicTypeSize) -> Void

    var body: some View {
        let _ = onRead(dynamicTypeSize)
        Color.clear
    }
}

@MainActor
private final class StubRootAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}
