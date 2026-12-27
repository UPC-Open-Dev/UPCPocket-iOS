import SwiftUI
import UIKit

/// Tracks root tab selection, lazy mounting order, dynamic 4/5 tab config, and horizontal-paging locks.
@Observable
final class CampusRootTabs {
    static let diningTabDefaultsKey = "ui.diningBottomTabEnabled"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var diningBottomTabEnabled: Bool
    private(set) var selection: CampusDestination
    private(set) var visited: [CampusDestination]
    private var pagingLocks: Set<String> = []

    var isPagingLocked: Bool { !pagingLocks.isEmpty }

    var destinations: [CampusDestination] {
        diningBottomTabEnabled
            ? CampusDestination.allCases
            : CampusDestination.allCases.filter { $0 != .dining }
    }

    init(initial: CampusDestination = .home, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let enabled: Bool
        if defaults.object(forKey: Self.diningTabDefaultsKey) == nil {
            enabled = true
        } else {
            enabled = defaults.bool(forKey: Self.diningTabDefaultsKey)
        }
        diningBottomTabEnabled = enabled
        let resolvedInitial = (!enabled && initial == .dining) ? .home : initial
        selection = resolvedInitial
        visited = [resolvedInitial]
    }

    func setDiningBottomTabEnabled(_ enabled: Bool) {
        guard diningBottomTabEnabled != enabled else { return }
        diningBottomTabEnabled = enabled
        defaults.set(enabled, forKey: Self.diningTabDefaultsKey)
        if !enabled {
            visited.removeAll { $0 == .dining }
            if selection == .dining {
                ensureVisited(.home)
                selection = .home
            }
        }
    }

    func select(_ tab: CampusDestination) {
        guard destinations.contains(tab) else { return }
        ensureVisited(tab)
        selection = tab
    }

    func ensureVisited(_ tab: CampusDestination) {
        guard destinations.contains(tab) else { return }
        if !visited.contains(tab) { visited.append(tab) }
    }

    func adjacentDestinations(for tab: CampusDestination) -> [CampusDestination] {
        let all = destinations
        guard let index = all.firstIndex(of: tab) else { return [] }
        var neighbors: [CampusDestination] = []
        if index + 1 < all.count { neighbors.append(all[index + 1]) }
        if index - 1 >= 0 { neighbors.append(all[index - 1]) }
        return neighbors
    }

    func setPagingLocked(_ locked: Bool, reason: String) {
        if locked {
            pagingLocks.insert(reason)
        } else {
            pagingLocks.remove(reason)
        }
    }

    func isActive(_ tab: CampusDestination, atRoot: Bool) -> Bool {
        atRoot && selection == tab
    }
}

/// Decouples navigation stack changes from the root view and sibling tab trees.
@MainActor @Observable
final class CampusRouter {
    var path: [CampusPage] = []

    var atRoot: Bool { path.isEmpty }

    func push(_ page: CampusPage) {
        path.append(page)
    }

    func popToRoot() {
        path.removeAll()
    }

    func setRootPath(_ pages: [CampusPage]) {
        path = pages
    }
}

/// Carries high-frequency paging progress exclusively to the bottom dock and visibility chrome.
@MainActor @Observable
final class CampusTabChromeState {
    var liveProgress: CGFloat? = nil
    var isInteractivePaging = false
}

/// Isolates services filter and search text from the root container.
@MainActor @Observable
final class ServicesFilterState {
    var category: ServiceCategory = .all
    var query = ""
}

/// Isolates timetable focused day state from the root container.
@MainActor @Observable
final class TimetableFocusState {
    var focusedDay: String?
}

/// Isolates widget deep-link todo sheet presentation from the root container.
@MainActor @Observable
final class WidgetTodoModalState {
    var modal: WidgetTodoModal?
}

struct CampusTabPages<Screen: View>: View {
    let tabs: CampusRootTabs
    let atRoot: Bool
    @ViewBuilder let screen: (CampusDestination) -> Screen

    var body: some View {
        ForEach(tabs.visited) { item in
            screen(item)
                .modifier(TabVisibility(tabs: tabs, item: item, atRoot: atRoot))
        }
    }
}

// Observe selection below the page builder. Switching between visited tabs
// must not re-evaluate all four screens and their grids.
private struct TabVisibility: ViewModifier {
    let tabs: CampusRootTabs
    let item: CampusDestination
    let atRoot: Bool

    func body(content: Content) -> some View {
        let selected = tabs.selection == item
        let active = tabs.isActive(item, atRoot: atRoot)
        content
            .environment(\.isTabSelected, selected)
            .environment(\.isTabActive, active)
            .scrollIndicators(active ? .automatic : .hidden)
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(selected ? 1 : 0)
    }
}

struct CampusTabNavigation: ViewModifier {
    let tabs: CampusRootTabs

    func body(content: Content) -> some View {
        content
            .animation(nil, value: tabs.selection)
            .navigationTitle(tabs.selection.navigationTitle)
    }
}

extension EnvironmentValues {
    // A selected root stays visible underneath a push or an interactive pop.
    @Entry var isTabSelected = true
    @Entry var isTabActive = true
    // Adjacent pages remain temporarily visible while interactively paging.
    @Entry var isTabVisible = true
}

/// UIKit needs a single eligible vertical scroll view for a status-bar tap.
/// Place this inside the root scroll content so it touches only its own ancestor.
struct TabScrollAnchor: UIViewRepresentable {
    @Environment(\.isTabActive) private var active

    func makeUIView(context: Context) -> Marker { Marker() }

    func updateUIView(_ view: Marker, context: Context) {
        view.active = active
    }

    final class Marker: UIView {
        var active = true {
            didSet { if oldValue != active { updateScrollView() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { updateScrollView() }
        }

        private func updateScrollView() {
            var current = superview
            while let view = current {
                if let scroll = view as? UIScrollView {
                    // UIKit exposes scroll descendants independently of the SwiftUI parent.
                    scroll.accessibilityElementsHidden = !active
                    scroll.scrollsToTop = active
                    return
                }
                current = view.superview
            }
        }
    }
}
