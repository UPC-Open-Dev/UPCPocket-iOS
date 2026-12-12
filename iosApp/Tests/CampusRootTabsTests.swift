import SwiftUI
import UIKit
import XCTest
@testable import UPCPocket

@MainActor
final class CampusRootTabsTests: XCTestCase {
    func testOnlyVisitedTabsAreMountedAndDetailsDeactivateAllRoots() {
        for first in CampusDestination.allCases {
            let tabs = CampusRootTabs(initial: first)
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
}
