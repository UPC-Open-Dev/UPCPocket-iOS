import SwiftUI
import UIKit

/// Horizontal UIKit paging container that hosts lazily mounted SwiftUI root tabs and drives live dock progress.
struct CampusTabPager<Screen: View>: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.homePreferences) private var homePreferences
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.homeworkStore) private var homeworkStore
    @Environment(SchoolAccountModel.self) private var schoolAccount

    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let onSelect: (CampusDestination) -> Void
    @ViewBuilder let screen: (CampusDestination) -> Screen

    var body: some View {
        CampusTabPagerRepresentable(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: appearance,
            homePreferences: homePreferences,
            diagnostics: diagnostics,
            toastCenter: toastCenter,
            homeworkStore: homeworkStore,
            schoolAccount: schoolAccount,
            selection: tabs.selection,
            visited: tabs.visited,
            destinations: tabs.destinations,
            isPagingLocked: tabs.isPagingLocked,
            atRoot: router.atRoot,
            isInteractivePaging: chrome.isInteractivePaging,
            userInterfaceStyle: appearance.mode.userInterfaceStyle,
            onSelect: onSelect,
            screen: screen
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
    }
}

private extension AppearanceMode {
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct CampusTabPagerRepresentable<Screen: View>: UIViewControllerRepresentable {
    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let appearance: AppearanceModel
    let homePreferences: HomePreferencesModel
    let diagnostics: DiagnosticSettingsModel
    let toastCenter: PocketToastCenter
    let homeworkStore: LearningAssignmentStore
    let schoolAccount: SchoolAccountModel
    let selection: CampusDestination
    let visited: [CampusDestination]
    let destinations: [CampusDestination]
    let isPagingLocked: Bool
    let atRoot: Bool
    let isInteractivePaging: Bool
    let userInterfaceStyle: UIUserInterfaceStyle
    let onSelect: (CampusDestination) -> Void
    let screen: (CampusDestination) -> Screen

    func makeUIViewController(context: Context) -> CampusTabPagerController<Screen> {
        CampusTabPagerController(
            tabs: tabs,
            router: router,
            chrome: chrome,
            appearance: appearance,
            homePreferences: homePreferences,
            diagnostics: diagnostics,
            toastCenter: toastCenter,
            homeworkStore: homeworkStore,
            schoolAccount: schoolAccount,
            userInterfaceStyle: userInterfaceStyle,
            onSelect: onSelect,
            screen: screen
        )
    }

    func updateUIViewController(_ controller: CampusTabPagerController<Screen>, context: Context) {
        controller.update(userInterfaceStyle: userInterfaceStyle, deferObservableMutations: true)
    }
}

final class CampusPagingScrollView: UIScrollView {
    var canStartHorizontalPan: ((_ velocity: CGPoint, _ location: CGPoint) -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
           let pan = gestureRecognizer as? UIPanGestureRecognizer {
            guard isScrollEnabled else { return false }
            let velocity = pan.velocity(in: self)
            let location = pan.location(in: superview ?? self)
            if let canStartHorizontalPan, !canStartHorizontalPan(velocity, location) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

@MainActor
final class CampusTabPagerController<Screen: View>: UIViewController, UIScrollViewDelegate {
    private let tabs: CampusRootTabs
    private let router: CampusRouter
    private let chrome: CampusTabChromeState
    private let appearance: AppearanceModel
    private let homePreferences: HomePreferencesModel
    private let diagnostics: DiagnosticSettingsModel
    private let toastCenter: PocketToastCenter
    private let homeworkStore: LearningAssignmentStore
    private let schoolAccount: SchoolAccountModel
    private let onSelect: (CampusDestination) -> Void
    private let screen: (CampusDestination) -> Screen

    let pagingScrollView = CampusPagingScrollView()
    private var hosts: [CampusDestination: UIHostingController<TabPagerPage<Screen>>] = [:]
    private var isAdjustingLayout = false
    private(set) var isUserInteracting = false
    private var lastSyncedSelection: CampusDestination
    private var lastSyncedDestinations: [CampusDestination]
    private var lastLayoutSize: CGSize = .zero
    private var prewarmTask: Task<Void, Never>?
    private var deferredChromeClearTask: Task<Void, Never>?
    private var deferredMountTask: Task<Void, Never>?

    var mountedDestinations: Set<CampusDestination> { Set(hosts.keys) }

    func mountedPageView(for destination: CampusDestination) -> UIView? {
        hosts[destination]?.view
    }

    init(
        tabs: CampusRootTabs,
        router: CampusRouter,
        chrome: CampusTabChromeState,
        appearance: AppearanceModel,
        homePreferences: HomePreferencesModel,
        diagnostics: DiagnosticSettingsModel,
        toastCenter: PocketToastCenter,
        homeworkStore: LearningAssignmentStore? = nil,
        schoolAccount: SchoolAccountModel,
        userInterfaceStyle: UIUserInterfaceStyle = .unspecified,
        onSelect: @escaping (CampusDestination) -> Void,
        screen: @escaping (CampusDestination) -> Screen
    ) {
        self.tabs = tabs
        self.router = router
        self.chrome = chrome
        self.appearance = appearance
        self.homePreferences = homePreferences
        self.diagnostics = diagnostics
        self.toastCenter = toastCenter
        self.homeworkStore = homeworkStore ?? .inMemory()
        self.schoolAccount = schoolAccount
        self.onSelect = onSelect
        self.screen = screen
        self.lastSyncedSelection = tabs.selection
        self.lastSyncedDestinations = tabs.destinations
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = userInterfaceStyle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        prewarmTask?.cancel()
        deferredChromeClearTask?.cancel()
        deferredMountTask?.cancel()
    }

    override var keyCommands: [UIKeyCommand]? {
        guard router.atRoot else { return nil }
        return tabs.destinations.enumerated().map { index, item in
            let command = UIKeyCommand(
                title: item.title,
                action: #selector(handleTabShortcut(_:)),
                input: "\(index + 1)",
                modifierFlags: .command
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func handleTabShortcut(_ sender: UIKeyCommand) {
        guard router.atRoot,
              let input = sender.input,
              let number = Int(input),
              tabs.destinations.indices.contains(number - 1) else { return }
        PocketHaptics.selection()
        onSelect(tabs.destinations[number - 1])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        pagingScrollView.isPagingEnabled = true
        pagingScrollView.showsHorizontalScrollIndicator = false
        pagingScrollView.showsVerticalScrollIndicator = false
        pagingScrollView.alwaysBounceVertical = false
        pagingScrollView.alwaysBounceHorizontal = true
        pagingScrollView.isDirectionalLockEnabled = true
        pagingScrollView.contentInsetAdjustmentBehavior = .never
        pagingScrollView.scrollsToTop = false
        pagingScrollView.backgroundColor = .clear
        pagingScrollView.accessibilityIdentifier = "campus.rootPager"
        pagingScrollView.delegate = self
        pagingScrollView.canStartHorizontalPan = { [weak self] velocity, location in
            guard let self else { return false }
            guard abs(velocity.x) > abs(velocity.y) * 1.15 else { return false }
            if self.pagingScrollView.contentOffset.x <= 1, velocity.x > 0, location.x < 24 {
                return false
            }
            return true
        }
        view.addSubview(pagingScrollView)

        syncFromState()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0, size != lastLayoutSize else { return }

        isAdjustingLayout = true
        defer { isAdjustingLayout = false }

        lastLayoutSize = size
        pagingScrollView.frame = view.bounds
        pagingScrollView.contentSize = CGSize(
            width: size.width * CGFloat(tabs.destinations.count),
            height: size.height
        )
        layoutMountedPages(for: size)
        if !isUserInteracting {
            let offsetX = targetOffsetX(for: tabs.selection, width: size.width)
            if abs(pagingScrollView.contentOffset.x - offsetX) > 0.5 {
                pagingScrollView.setContentOffset(CGPoint(x: offsetX, y: 0), animated: false)
            }
        }
    }

    func update(userInterfaceStyle: UIUserInterfaceStyle? = nil, deferObservableMutations: Bool = false) {
        if let userInterfaceStyle, overrideUserInterfaceStyle != userInterfaceStyle {
            overrideUserInterfaceStyle = userInterfaceStyle
        }
        syncFromState(deferObservableMutations: deferObservableMutations)
    }

    private func clearChromePagingState(deferred: Bool) {
        deferredChromeClearTask?.cancel()
        deferredChromeClearTask = nil
        guard chrome.isInteractivePaging || chrome.liveProgress != nil else { return }
        if deferred {
            deferredChromeClearTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, !self.isUserInteracting else { return }
                self.deferredChromeClearTask = nil
                if self.chrome.isInteractivePaging {
                    self.chrome.isInteractivePaging = false
                }
                if self.chrome.liveProgress != nil {
                    self.chrome.liveProgress = nil
                }
            }
        } else {
            chrome.isInteractivePaging = false
            chrome.liveProgress = nil
        }
    }

    private func syncFromState(deferObservableMutations: Bool = false) {
        let currentDestinations = tabs.destinations
        let destinationsChanged = currentDestinations != lastSyncedDestinations
        if destinationsChanged {
            lastSyncedDestinations = currentDestinations
            let allowed = Set(currentDestinations)
            for (item, host) in hosts where !allowed.contains(item) {
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
                hosts.removeValue(forKey: item)
            }
            let size = view.bounds.size
            if size.width > 0 && size.height > 0 {
                isAdjustingLayout = true
                pagingScrollView.contentSize = CGSize(
                    width: size.width * CGFloat(currentDestinations.count),
                    height: size.height
                )
                layoutMountedPages(for: size)
                let offsetX = targetOffsetX(for: tabs.selection, width: size.width)
                pagingScrollView.setContentOffset(CGPoint(x: offsetX, y: 0), animated: false)
                isAdjustingLayout = false
            }
        }

        mountVisitedPages()

        let canScroll = router.atRoot && !tabs.isPagingLocked
        pagingScrollView.isScrollEnabled = canScroll
        if isUserInteracting && (!canScroll || !chrome.isInteractivePaging) {
            cancelInteractivePaging(deferObservableMutations: deferObservableMutations)
        }

        syncAccessibilityVisibility()
        syncSelectionOffsetIfNeeded(deferObservableMutations: deferObservableMutations)
    }

    private func mountVisitedPages() {
        let size = view.bounds.size
        var addedAny = false
        for item in tabs.visited where hosts[item] == nil {
            let page = TabPagerPage(
                tabs: tabs,
                router: router,
                chrome: chrome,
                appearance: appearance,
                homePreferences: homePreferences,
                diagnostics: diagnostics,
                toastCenter: toastCenter,
                homeworkStore: homeworkStore,
                schoolAccount: schoolAccount,
                item: item,
                screen: screen
            )
            let host = UIHostingController(rootView: page)
            host.view.backgroundColor = .clear
            host.safeAreaRegions = .all
            addChild(host)
            pagingScrollView.addSubview(host.view)
            host.didMove(toParent: self)
            hosts[item] = host
            addedAny = true
        }
        if addedAny && size.width > 0 && size.height > 0 {
            layoutMountedPages(for: size)
        }
    }

    private func layoutMountedPages(for size: CGSize) {
        for (index, item) in tabs.destinations.enumerated() {
            guard let host = hosts[item] else { continue }
            let targetFrame = CGRect(
                x: CGFloat(index) * size.width,
                y: 0,
                width: size.width,
                height: size.height
            )
            if host.view.frame != targetFrame {
                host.view.frame = targetFrame
            }
        }
    }

    private func syncAccessibilityVisibility() {
        for (item, host) in hosts {
            let active = tabs.isActive(item, atRoot: router.atRoot) && !chrome.isInteractivePaging
            if host.view.accessibilityElementsHidden == active {
                host.view.accessibilityElementsHidden = !active
            }
        }
    }

    private func syncSelectionOffsetIfNeeded(deferObservableMutations: Bool = false) {
        let width = view.bounds.width
        let targetX = targetOffsetX(for: tabs.selection, width: width)
        let selectionChanged = lastSyncedSelection != tabs.selection
        lastSyncedSelection = tabs.selection

        guard width > 0 else { return }
        if !isUserInteracting || (!pagingScrollView.isDragging && selectionChanged) {
            if isUserInteracting {
                isUserInteracting = false
                clearChromePagingState(deferred: deferObservableMutations)
            }
            if abs(pagingScrollView.contentOffset.x - targetX) > 0.5 || pagingScrollView.isDecelerating {
                pagingScrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
            }
            if selectionChanged && router.atRoot {
                scheduleAdjacentPrewarm(around: tabs.selection)
            }
        }
    }

    private func targetOffsetX(for destination: CampusDestination, width: CGFloat) -> CGFloat {
        let index = tabs.destinations.firstIndex(of: destination) ?? 0
        return CGFloat(index) * width
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        prewarmTask?.cancel()
        isUserInteracting = true
        chrome.isInteractivePaging = true
        for neighbor in tabs.adjacentDestinations(for: tabs.selection) {
            tabs.ensureVisited(neighbor)
        }
        mountVisitedPages()
        syncAccessibilityVisibility()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingLayout, isUserInteracting else { return }
        let width = view.bounds.width
        guard width > 0 else { return }

        let all = tabs.destinations
        let raw = scrollView.contentOffset.x / width
        chrome.liveProgress = CampusTabDragMath.rubberBand(raw, maxIndex: CGFloat(max(0, all.count - 1)))

        let lower = max(0, min(all.count - 1, Int(floor(raw))))
        let upper = max(0, min(all.count - 1, Int(ceil(raw))))
        let missing = Set([lower, upper]).map { all[$0] }.filter { hosts[$0] == nil }
        if !missing.isEmpty && deferredMountTask == nil {
            deferredMountTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.deferredMountTask = nil
                var mountedNew = false
                for destination in missing where self.hosts[destination] == nil {
                    self.tabs.ensureVisited(destination)
                    mountedNew = true
                }
                if mountedNew {
                    self.mountVisitedPages()
                    self.syncAccessibilityVisibility()
                }
            }
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            finishInteractivePaging()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishInteractivePaging()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if isUserInteracting {
            finishInteractivePaging()
        }
    }

    private func finishInteractivePaging() {
        let all = tabs.destinations
        let width = view.bounds.width
        let targetIndex: Int = if width > 0 {
            CampusTabDragMath.resolvedDropIndex(progress: pagingScrollView.contentOffset.x / width, count: all.count)
        } else {
            all.firstIndex(of: tabs.selection) ?? 0
        }
        let target = all[targetIndex]

        isUserInteracting = false
        chrome.isInteractivePaging = false
        chrome.liveProgress = nil

        if target != tabs.selection {
            lastSyncedSelection = target
            PocketHaptics.selection()
            onSelect(target)
        } else {
            syncAccessibilityVisibility()
        }
        if width > 0 {
            let alignedX = CGFloat(targetIndex) * width
            if abs(pagingScrollView.contentOffset.x - alignedX) > 0.5 {
                pagingScrollView.setContentOffset(CGPoint(x: alignedX, y: 0), animated: false)
            }
        }
        scheduleAdjacentPrewarm(around: target)
    }

    private func cancelInteractivePaging(deferObservableMutations: Bool = false) {
        isUserInteracting = false
        clearChromePagingState(deferred: deferObservableMutations)
        let width = view.bounds.width
        if width > 0 {
            pagingScrollView.setContentOffset(CGPoint(x: targetOffsetX(for: tabs.selection, width: width), y: 0), animated: false)
        }
    }

    private func scheduleAdjacentPrewarm(around destination: CampusDestination) {
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled, self.router.atRoot, !self.isUserInteracting,
                  self.tabs.selection == destination else { return }
            if let neighbor = self.tabs.adjacentDestinations(for: destination).first(where: { !self.tabs.visited.contains($0) }) {
                self.tabs.ensureVisited(neighbor)
                self.mountVisitedPages()
                self.syncAccessibilityVisibility()
            }
        }
    }
}

private struct TabPagerPage<Screen: View>: View {
    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let appearance: AppearanceModel
    let homePreferences: HomePreferencesModel
    let diagnostics: DiagnosticSettingsModel
    let toastCenter: PocketToastCenter
    let homeworkStore: LearningAssignmentStore
    let schoolAccount: SchoolAccountModel
    let item: CampusDestination
    @ViewBuilder let screen: (CampusDestination) -> Screen

    var body: some View {
        screen(item)
            .modifier(TabPageEnvironment(
                appearance: appearance,
                homePreferences: homePreferences,
                diagnostics: diagnostics,
                toastCenter: toastCenter,
                homeworkStore: homeworkStore,
                schoolAccount: schoolAccount
            ))
            .modifier(TabPagerVisibility(
                tabs: tabs,
                router: router,
                chrome: chrome,
                item: item
            ))
    }
}

private struct TabPageEnvironment: ViewModifier {
    let appearance: AppearanceModel
    let homePreferences: HomePreferencesModel
    let diagnostics: DiagnosticSettingsModel
    let toastCenter: PocketToastCenter
    let homeworkStore: LearningAssignmentStore
    let schoolAccount: SchoolAccountModel

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.mode.colorScheme)
            .fontDesign(appearance.fontFamily.fontDesign)
            .tint(appearance.resolvedAccentColor)
            .environment(\.appearance, appearance)
            .environment(\.homePreferences, homePreferences)
            .environment(\.diagnostics, diagnostics)
            .environment(\.toastCenter, toastCenter)
            .environment(\.homeworkStore, homeworkStore)
            .environment(schoolAccount)
    }
}

// Observe selection/paging below screen(item) so swipes and tab switches do not re-evaluate root views.
private struct TabPagerVisibility: ViewModifier {
    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let item: CampusDestination

    func body(content: Content) -> some View {
        let selected = tabs.selection == item
        let active = tabs.isActive(item, atRoot: router.atRoot) && !chrome.isInteractivePaging
        let visible = selected || chrome.isInteractivePaging
        content
            .environment(\.isTabSelected, selected)
            .environment(\.isTabActive, active)
            .environment(\.isTabVisible, visible)
            .scrollIndicators(active ? .automatic : .hidden)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
    }
}
