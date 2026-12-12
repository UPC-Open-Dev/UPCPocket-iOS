import SwiftUI
import UIKit

/// Only destinations that have actually been selected participate in root layout.
@Observable
final class CampusRootTabs {
    private(set) var selection: CampusDestination
    private(set) var visited: [CampusDestination]

    init(initial: CampusDestination = .home) {
        selection = initial
        visited = [initial]
    }

    func select(_ tab: CampusDestination) {
        if !visited.contains(tab) { visited.append(tab) }
        selection = tab
    }

    func isActive(_ tab: CampusDestination, atRoot: Bool) -> Bool {
        atRoot && selection == tab
    }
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
