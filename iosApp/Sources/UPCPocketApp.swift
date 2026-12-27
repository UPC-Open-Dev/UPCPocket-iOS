import SwiftUI
import UIKit
import UPCPocketKit

@main
@MainActor
struct UPCPocketApp: App {
    @State private var timetable: TimetableModel
    @State private var schoolAccount: SchoolAccountModel
    @State private var services = ServiceDirectory()
    @State private var planner = LocalPlanner(focusNotifications: .live, backgroundFileStorage: true)
    @State private var homework = LearningAssignmentStore()
    @State private var imported: ImportedTimetableStore
    @State private var customCourses = CustomTimetableCourseStore()
    @State private var power: PowerModel
    @State private var cardBalance: CardBalanceModel
    @State private var featureStore: CampusFeatureStore
    @State private var appearance: AppearanceModel
    @State private var homePreferences = HomePreferencesModel()
    @State private var diagnostics: DiagnosticSettingsModel
    @State private var toastCenter = PocketToastCenter()
    @State private var widgetBridge: TimetableWidgetBridge
    @State private var cardWidgetBridge: CardBalanceWidgetBridge
    @State private var powerWidgetBridge: PowerWidgetBridge
    @State private var todoWidgetBridge: TodoWidgetBridge

    init() {
        TaskReminders.installPresenter()
        let diagnosticsModel = DiagnosticSettingsModel()
        let timetableModel = TimetableModel(service: SchoolKitService(), diagnostics: diagnosticsModel)
        let importedStore = ImportedTimetableStore()
        let appearanceModel = AppearanceModel()
        let bridge = TimetableWidgetBridge(diagnostics: diagnosticsModel)
        let cardBridge = CardBalanceWidgetBridge(diagnostics: diagnosticsModel)
        let powerBridge = PowerWidgetBridge(diagnostics: diagnosticsModel)
        let todoBridge = TodoWidgetBridge(diagnostics: diagnosticsModel)
        let account = SchoolAccountModel()
        let balance = CardBalanceModel(diagnostics: diagnosticsModel)
        let powerModel = PowerModel(diagnostics: diagnosticsModel)
        let features = CampusFeatureStore(diagnostics: diagnosticsModel)
        let coordinator = AccountCleanupCoordinator(
            signOutChaoxing: { features.signOutChaoxing() },
            clearCardBalance: { try await balance.clearForAccountChange() },
            clearGrades: { try await features.clearGradesForAccountChange() },
            clearCurriculumTarget: { try features.clearCurriculumTargetForAccountChange() },
            clearWidgetBridge: {
                try await bridge.clearForAccountChange(
                    showImported: UserDefaults.standard.bool(forKey: "timetable.showImported"),
                    palette: appearanceModel.palette
                )
            },
            clearCardBalanceWidget: { try await cardBridge.clearForAccountChange() },
            clearDiagnostics: { try await diagnosticsModel.clearForAccountChange() }
        )
        account.onAccountCleanup = {
            try await coordinator.run()
        }
        _diagnostics = State(initialValue: diagnosticsModel)
        _timetable = State(initialValue: timetableModel)
        _imported = State(initialValue: importedStore)
        _appearance = State(initialValue: appearanceModel)
        _widgetBridge = State(initialValue: bridge)
        _cardWidgetBridge = State(initialValue: cardBridge)
        _powerWidgetBridge = State(initialValue: powerBridge)
        _todoWidgetBridge = State(initialValue: todoBridge)
        _schoolAccount = State(initialValue: account)
        _cardBalance = State(initialValue: balance)
        _power = State(initialValue: powerModel)
        _featureStore = State(initialValue: features)
    }

    var body: some Scene {
        WindowGroup {
            CampusRootView(
                timetable: timetable,
                services: services,
                planner: planner,
                power: power,
                cardBalance: cardBalance,
                featureStore: featureStore,
                imported: imported,
                customCourses: customCourses,
                widgetBridge: widgetBridge,
                cardWidgetBridge: cardWidgetBridge,
                powerWidgetBridge: powerWidgetBridge,
                todoWidgetBridge: todoWidgetBridge
            )
            .environment(\.appearance, appearance)
            .environment(\.homePreferences, homePreferences)
            .environment(\.diagnostics, diagnostics)
            .environment(\.toastCenter, toastCenter)
            .environment(\.homeworkStore, homework)
            .environment(schoolAccount)
            .task { homework.restore() }
            .modifier(AppearanceTextSizeModifier(preference: appearance.textSize))
            .fontDesign(appearance.fontFamily.fontDesign)
            .preferredColorScheme(appearance.mode.colorScheme)
        }
    }
}

enum CampusDestination: String, CaseIterable, Identifiable, Sendable {
    case home, timetable, services, dining, focus

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .timetable: "课表"
        case .services: "服务"
        case .dining: "食堂"
        case .focus: "专注"
        }
    }

    var navigationTitle: String {
        switch self {
        case .services: "校园服务"
        case .dining: "食堂评价"
        case .focus: ""
        default: title
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .timetable: "calendar"
        case .services: "square.grid.3x3"
        case .dining: "fork.knife"
        case .focus: "timer"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .timetable: "calendar"
        case .services: "square.grid.3x3.fill"
        case .dining: "fork.knife.circle.fill"
        case .focus: "timer"
        }
    }
}

struct CourseEvalLaunchRequest: Hashable, Sendable {
    let query: String?
    let courseOnly: Bool
}

enum CampusPage: Hashable {
    case settings, homeSettings, appearance, widgets, about, userGuide, schoolAccount, classrooms, directory, floorPlan, curriculum, academicCalendar
    case campusMap(CampusMapRequest?)
    case sportsVenue(SportsVenue), library, power(CampusChoice), learningPlatforms
    case grades, eStation, jwxtExams, shiguang
    case cardBalance, lostFound, dining, courseEval(CourseEvalLaunchRequest?)
}

private enum ActiveGuidePresentation: String, Identifiable {
    case onboarding, onboardingReplay, whatsNew
    var id: String { rawValue }
}

enum WidgetTodoModal: Identifiable {
    case list(day: String)
    case editor(PlannerEditorState)

    var id: String {
        switch self {
        case .list(let day): "list-\(day)"
        case .editor(let state): "editor-\(state.id.uuidString)"
        }
    }
}

@MainActor
private final class CampusLinkCoordinator {
    var pendingLink = PendingWidgetLink.none
    var weekRequest = 0
}

struct CampusRootView: View {
    @Environment(\.appearance) private var appearance
    @Environment(SchoolAccountModel.self) private var schoolAccount
    let timetable: TimetableModel
    let services: ServiceDirectory
    let planner: LocalPlanner
    let power: PowerModel
    let cardBalance: CardBalanceModel
    let featureStore: CampusFeatureStore
    let imported: ImportedTimetableStore
    let customCourses: CustomTimetableCourseStore
    let widgetBridge: TimetableWidgetBridge
    let cardWidgetBridge: CardBalanceWidgetBridge
    let powerWidgetBridge: PowerWidgetBridge
    let todoWidgetBridge: TodoWidgetBridge

    @State private var homeAgendaCache = HomeAgendaCache()
    @State private var tabs = CampusRootTabs()
    @State private var router = CampusRouter()
    @State private var chrome = CampusTabChromeState()
    @State private var servicesFilter = ServicesFilterState()
    @State private var timetableFocus = TimetableFocusState()
    @State private var widgetTodoModal = WidgetTodoModalState()
    @State private var clock = CampusDisplayClock()
    @State private var browser = OfficialBrowserPresenter()
    @State private var linkState = CampusLinkCoordinator()
    @State private var guideStore = GuidePreferencesStore()
    @State private var activeGuide: ActiveGuidePresentation?
    @State private var pendingGuideAction: (@MainActor () -> Void)?
    @State private var autoGuideEvaluated = false
    @AppStorage("timetable.showImported") private var showImported = false

    private var hasPendingDeepLink: Bool {
        if case .none = linkState.pendingLink { return false }
        return true
    }

    private var autoGuideEvaluationKey: String {
        "\(schoolAccount.status)|\(tabs.selection.rawValue)|\(router.atRoot)|\(widgetTodoModal.modal != nil)|\(timetable.login != nil)|\(hasPendingDeepLink)|\(activeGuide != nil)|\(autoGuideEvaluated)"
    }

    private var onboardingBinding: Binding<ActiveGuidePresentation?> {
        Binding(
            get: {
                guard let activeGuide, activeGuide == .onboarding || activeGuide == .onboardingReplay else { return nil }
                return activeGuide
            },
            set: { next in
                if next == nil, activeGuide == .onboarding || activeGuide == .onboardingReplay {
                    dismissActiveGuide(markSeen: activeGuide == .onboarding)
                }
            }
        )
    }

    private var whatsNewBinding: Binding<Bool> {
        Binding(
            get: { activeGuide == .whatsNew },
            set: { isPresented in
                if !isPresented && activeGuide == .whatsNew {
                    dismissActiveGuide(markSeen: true)
                }
            }
        )
    }

    private var powerWidgetCampus: CampusChoice {
        EditionViews.online ? featureStore.preferences.preferredCampus : .tangdaowan
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            CampusNavigationHost(
                tabs: tabs,
                router: router,
                chrome: chrome,
                timetable: timetable,
                services: services,
                planner: planner,
                power: power,
                cardBalance: cardBalance,
                featureStore: featureStore,
                imported: imported,
                customCourses: customCourses,
                clock: clock,
                homeAgendaCache: homeAgendaCache,
                servicesFilter: servicesFilter,
                timetableFocus: timetableFocus,
                select: select,
                showTimetable: showTimetable(on:),
                openService: openService,
                openOfficial: { browser.open($0) },
                syncWidgetSnapshots: syncWidgetSnapshots,
                onOpenUserGuide: { router.push(.userGuide) },
                onOpenWhatsNew: {
                    guard widgetTodoModal.modal == nil, timetable.login == nil else { return }
                    activeGuide = .whatsNew
                },
                onOpenOnboarding: {
                    guard widgetTodoModal.modal == nil, timetable.login == nil else { return }
                    activeGuide = .onboardingReplay
                },
                canHandleGuideTarget: canHandleGuideTarget,
                handleGuideTarget: { target in handleGuideTarget(target, dismissGuideFirst: false) }
            )
            CampusDockOverlay(tabs: tabs, router: router, chrome: chrome, select: select)
        }
        .safeAreaInset(edge: .top) {
            ReminderReopenFeedback(model: planner).padding(.horizontal)
        }
        .pocketToastOverlay()
        .background {
            RootBackgroundCoordinator(
                browser: browser,
                clock: clock,
                timetable: timetable,
                planner: planner,
                power: power,
                cardBalance: cardBalance,
                featureStore: featureStore,
                imported: imported,
                customCourses: customCourses,
                widgetBridge: widgetBridge,
                cardWidgetBridge: cardWidgetBridge,
                powerWidgetBridge: powerWidgetBridge,
                todoWidgetBridge: todoWidgetBridge,
                isOnHomeRoot: { tabs.selection == .home && router.atRoot },
                initialImportedWeek: pendingImportedWeek,
                onIdlePrewarm: {
                    guard tabs.selection == .home, router.atRoot else { return }
                    tabs.ensureVisited(.timetable)
                },
                onWeekActionsReady: handleWeekActionsReady,
                onClearPendingJump: clearPendingWeek,
                syncWidgets: { now, force in await syncWidgets(now: now, force: force) }
            )
        }
        .modifier(RootTintModifier())
        .onOpenURL(perform: handleDeepLink)
        .modifier(CampusDeepLinkLifecycle(
            timetable: timetable,
            imported: imported,
            planner: planner,
            onImportedRestored: handleImportedRestored,
            onAccountStatusChanged: handleAccountStatusChanged,
            onCampusIndexReady: handleWeekActionsReady,
            onPlannerRestored: handlePlannerRestored
        ))
        .modifier(WidgetTodoModalPresenter(planner: planner, modalState: widgetTodoModal))
        .modifier(RootLoginPresenter(timetable: timetable))
        .task(id: autoGuideEvaluationKey) {
            evaluateAutoGuide()
        }
        .fullScreenCover(item: onboardingBinding, onDismiss: flushPendingGuideAction) { presentation in
            OnboardingOverlay(
                preferredCampus: featureStore.preferences.preferredCampus,
                surface: appearance.surface,
                mode: appearance.mode,
                onPreferredCampusChange: featureStore.setPreferredCampus,
                onSurfaceChange: { appearance.surface = $0 },
                onModeChange: { appearance.mode = $0 },
                onComplete: { openAccount in
                    if openAccount {
                        pendingGuideAction = { router.push(.schoolAccount) }
                    }
                    dismissActiveGuide(markSeen: presentation == .onboarding)
                },
                onOpenUserGuide: {
                    pendingGuideAction = { router.push(.userGuide) }
                    dismissActiveGuide(markSeen: presentation == .onboarding)
                },
                isReplay: presentation == .onboardingReplay
            )
            .environment(\.appearance, appearance)
            .fontDesign(appearance.fontFamily.fontDesign)
            .preferredColorScheme(appearance.mode.colorScheme)
        }
        .sheet(isPresented: whatsNewBinding, onDismiss: flushPendingGuideAction) {
            WhatsNewSheet(
                release: GuideEdition.currentRelease,
                canNavigate: canHandleGuideTarget,
                onAction: { target in handleGuideTarget(target, dismissGuideFirst: true) },
                onOpenUserGuide: {
                    pendingGuideAction = { router.push(.userGuide) }
                    dismissActiveGuide(markSeen: true)
                },
                onDismiss: { dismissActiveGuide(markSeen: true) }
            )
            .environment(\.appearance, appearance)
            .fontDesign(appearance.fontFamily.fontDesign)
            .preferredColorScheme(appearance.mode.colorScheme)
        }
    }

    private func evaluateAutoGuide() {
        guard !autoGuideEvaluated, schoolAccount.status != .loading else { return }
        let release = GuideEdition.currentRelease
        let prompt = GuidePolicy.resolveAutoPrompt(
            stored: guideStore.storedState,
            accountHasSavedCredentials: schoolAccount.hasSavedAccount,
            currentReleaseId: release.releaseId,
            hasWhatsNewItems: !release.highlights.isEmpty,
            homePageSettled: tabs.selection == .home && router.atRoot,
            pendingDeepLink: hasPendingDeepLink,
            blockingOverlayVisible: widgetTodoModal.modal != nil || timetable.login != nil || activeGuide != nil,
            alreadyEvaluatedThisSession: autoGuideEvaluated,
            suppressedByEnvironment: GuidePreferencesStore.isAutoPromptSuppressedByEnvironment
        )
        switch prompt {
        case .onboarding:
            autoGuideEvaluated = true
            activeGuide = .onboarding
        case .whatsNew:
            autoGuideEvaluated = true
            activeGuide = .whatsNew
        case .none:
            if tabs.selection == .home && router.atRoot
                && !GuidePreferencesStore.isAutoPromptSuppressedByEnvironment
                && GuidePolicy.shouldSilentlySyncGuideState(
                    stored: guideStore.storedState,
                    accountHasSavedCredentials: schoolAccount.hasSavedAccount,
                    currentReleaseId: release.releaseId,
                    hasWhatsNewItems: !release.highlights.isEmpty
                )
            {
                autoGuideEvaluated = true
                guideStore.markReleaseSeen(releaseId: release.releaseId)
            }
        }
    }

    private func dismissActiveGuide(markSeen: Bool) {
        let current = activeGuide
        activeGuide = nil
        guard markSeen else { return }
        let releaseId = GuideEdition.currentRelease.releaseId
        switch current {
        case .onboarding:
            guideStore.completeOnboarding(releaseId: releaseId)
        case .whatsNew:
            guideStore.markReleaseSeen(releaseId: releaseId)
        case .onboardingReplay, nil:
            break
        }
    }

    private func canHandleGuideTarget(_ target: GuideTarget) -> Bool {
        true
    }

    private func flushPendingGuideAction() {
        guard activeGuide == nil, let action = pendingGuideAction else { return }
        pendingGuideAction = nil
        action()
    }

    private func handleGuideTarget(_ target: GuideTarget, dismissGuideFirst: Bool) {
        if dismissGuideFirst && activeGuide != nil {
            pendingGuideAction = { applyGuideTarget(target) }
            dismissActiveGuide(markSeen: true)
            return
        }
        applyGuideTarget(target)
    }

    private func applyGuideTarget(_ target: GuideTarget) {
        switch target {
        case .tab(let destination):
            select(destination)
        case .settings:
            router.push(.settings)
        case .homeSettings:
            router.push(.homeSettings)
        case .appearance:
            router.push(.appearance)
        case .widgets:
            router.push(.widgets)
        case .about:
            router.push(.about)
        case .userGuide:
            router.push(.userGuide)
        case .schoolAccount:
            router.push(.schoolAccount)
        case .curriculum:
            router.push(.curriculum)
        case .academicCalendar:
            router.push(.academicCalendar)
        case .floorPlan:
            router.push(.floorPlan)
        case .campusMap:
            router.push(.campusMap(nil))
        case .classrooms:
            router.push(.classrooms)
        case .library:
            router.push(.library)
        case .directory:
            router.push(.directory)
        case .grades:
            router.push(.grades)
        case .eStation:
            router.push(.eStation)
        case .jwxtExams:
            router.push(.jwxtExams)
        case .shiguang:
            router.push(.shiguang)
        case .cardBalance:
            router.push(.cardBalance)
        case .lostFound:
            router.push(.lostFound)
        case .dining:
            if tabs.diningBottomTabEnabled {
                select(.dining)
            } else {
                router.push(.dining)
            }
        case .courseEval:
            router.push(.courseEval(nil))
        case .powerTangdaowan:
            router.push(.power(.tangdaowan))
        case .learningPlatforms:
            router.push(.learningPlatforms)
        }
    }

    private func select(_ item: CampusDestination) {
        chrome.isInteractivePaging = false
        chrome.liveProgress = nil
        if case .todo = linkState.pendingLink { linkState.pendingLink = .none }
        guard tabs.selection != item else { return }
        if item != .timetable { clearPendingWeek() }
        if !router.path.isEmpty { router.popToRoot() }
        tabs.select(item)
    }

    private func syncWidgetSnapshots() async -> [WidgetSnapshotSource: WidgetSnapshotWriteResult] {
        let now = Date.now
        let card = await cardWidgetBridge.sync(cardBalance: cardBalance, account: schoolAccount, now: now, force: true)
        let powerResult = await powerWidgetBridge.sync(power: power, campus: powerWidgetCampus, now: now, force: true)
        let todo = await todoWidgetBridge.sync(planner: planner, now: now, force: true)
        let timetableResult = await syncWidgets(now: now, force: true)
        return [.timetable: timetableResult, .cardBalance: card, .power: powerResult, .todo: todo]
    }

    @discardableResult
    private func syncWidgets(now: Date = .now, force: Bool = false) async -> WidgetSnapshotWriteResult {
        await widgetBridge.sync(
            timetable: timetable,
            imported: imported,
            account: schoolAccount,
            planner: planner,
            showImported: showImported,
            palette: appearance.palette,
            now: now,
            force: force,
            customCourses: customCourses
        )
    }

    private func handleDeepLink(_ url: URL) {
        guard let link = CampusDeepLink.parse(url) else { return }
        clearPendingWeek()
        if let ready = linkState.pendingLink.receive(link, plannerReady: planner.hasRestored) {
            open(ready)
        }
    }

    private func handleImportedRestored() {
        guard case .imported = linkState.pendingLink else { return }
        if let index = imported.index, let week = pendingImportedWeek(in: index) {
            imported.select(week)
        }
        linkState.pendingLink = .none
    }

    private func handleAccountStatusChanged(old: SchoolAccountModel.Status, status: SchoolAccountModel.Status) {
        guard old == .loading, status != .loading,
              let day = linkState.pendingLink.takeAccountDay(
                viewingCampus: tabs.selection == .timetable && !showImported,
                focusedDay: timetableFocus.focusedDay
              ), !schoolAccount.isChanging, !schoolAccount.cleanupRequired else { return }
        showTimetable(on: day)
    }

    private func handlePlannerRestored() {
        if let link = linkState.pendingLink.takeTodo() { open(link) }
    }

    private func handleWeekActionsReady() {
        let campusIndexIsPending: Bool = switch timetable.index {
        case .idle, .loading: true
        case .ready, .failed: false
        }
        guard timetable.allowsWeekActions, !campusIndexIsPending,
              let day = linkState.pendingLink.takeCampusDay(
                viewingCampus: tabs.selection == .timetable && !showImported,
                focusedDay: timetableFocus.focusedDay,
                session: timetable.sessionGeneration
              ) else { return }
        selectCampusWeek(on: day)
    }

    private func open(_ link: CampusDeepLink) {
        switch link {
        case .timetable(let day):
            widgetTodoModal.modal = nil
            if !router.path.isEmpty { router.popToRoot() }
            showTimetable(on: day)
        case .account:
            widgetTodoModal.modal = nil
            tabs.select(.home)
            router.setRootPath([.schoolAccount])
        case .cardBalance:
            widgetTodoModal.modal = nil
            tabs.select(.home)
            router.setRootPath([.cardBalance])
        case .power:
            widgetTodoModal.modal = nil
            tabs.select(.home)
            router.setRootPath([.power(powerWidgetCampus)])
        case .todo(let action):
            let today = CampusClock.day(.now)
            switch action {
            case .list:
                widgetTodoModal.modal = .list(day: today)
            case .create:
                widgetTodoModal.modal = planner.storageIssue == nil
                    ? .editor(PlannerEditorState(day: today, newTodo: true))
                    : .list(day: today)
            case .item(let id):
                if planner.storageIssue == nil,
                   let existing = planner.allItems.first(where: { $0.id == id }) {
                    widgetTodoModal.modal = .editor(PlannerEditorState(item: existing, day: today))
                } else {
                    widgetTodoModal.modal = .list(day: today)
                }
            }
        }
    }

    private func clearPendingWeek() {
        linkState.weekRequest &+= 1
        linkState.pendingLink.clearWeek()
        timetable.clearLoginJump()
    }

    private func showTimetable(on day: String) {
        timetableFocus.focusedDay = day
        select(.timetable)
        clearPendingWeek()
        if showImported {
            if !imported.hasRestored {
                linkState.pendingLink = .imported(day)
            } else if let week = imported.index?.activeWeek(on: day), imported.selection != week {
                imported.select(week)
            }
            return
        }
        if schoolAccount.status == .loading {
            linkState.pendingLink = .account(day)
            return
        }
        let campusIndexIsPending: Bool = switch timetable.index {
        case .idle, .loading: true
        case .ready, .failed: false
        }
        if !timetable.allowsWeekActions || campusIndexIsPending,
           let authorization = schoolAccount.authorizationToken() {
            linkState.pendingLink = .campus(day: day, authorization: authorization, session: timetable.sessionGeneration)
            timetable.setLoginJump(day: day, token: authorization)
        } else {
            selectCampusWeek(on: day)
        }
    }

    private func pendingImportedWeek(in index: SchoolIndex) -> WeekSelection? {
        guard case .imported(let day) = linkState.pendingLink else { return nil }
        return Self.restoredImportedWeek(
            pendingDay: day,
            focusedDay: timetableFocus.focusedDay,
            isViewingImportedTimetable: tabs.selection == .timetable && showImported,
            index: index,
            current: imported.selection
        )
    }

    static func restoredImportedWeek(
        pendingDay: String?,
        focusedDay: String?,
        isViewingImportedTimetable: Bool,
        index: SchoolIndex?,
        current: WeekSelection?
    ) -> WeekSelection? {
        guard isViewingImportedTimetable, let pendingDay, pendingDay == focusedDay,
              let target = index?.activeWeek(on: pendingDay), target != current else { return nil }
        return target
    }

    private func selectCampusWeek(on day: String) {
        guard let authorization = schoolAccount.authorizationToken(),
              let week = timetable.index.value?.activeWeek(on: day), timetable.selection != week else { return }
        let session = timetable.sessionGeneration
        let request = linkState.weekRequest
        Task {
            guard request == linkState.weekRequest, authorization.isValid(), session == timetable.sessionGeneration,
                  tabs.selection == .timetable, !showImported, timetableFocus.focusedDay == day else { return }
            await timetable.select(week)
        }
    }

    private func openService(_ service: CampusService) {
        switch service.route {
        case .grades:
            router.push(.grades)
        case .classrooms:
            router.push(.classrooms)
        case .directory:
            router.push(.directory)
        case .campusMap:
            router.push(.campusMap(nil))
        case .floorPlan:
            router.push(.floorPlan)
        case .curriculum:
            router.push(.curriculum)
        case .academicCalendar:
            router.push(.academicCalendar)
        case .sportsVenue(let venue):
            router.push(.sportsVenue(venue))
        case .library:
            router.push(.library)
        case .power(let campus):
            router.push(.power(campus))
        case .eStation:
            router.push(.eStation)
        case .jwxtExams:
            router.push(.jwxtExams)
        case .shiguang:
            router.push(.shiguang)
        case .cardBalance:
            router.push(.cardBalance)
        case .lostFound:
            router.push(.lostFound)
        case .dining:
            if tabs.diningBottomTabEnabled {
                select(.dining)
            } else {
                router.push(.dining)
            }
        case .courseEval:
            router.push(.courseEval(nil))
        case .learningPlatforms:
            router.push(.learningPlatforms)
        case .web(let url):
            browser.open(url)
        }
    }
}

private struct CampusNavigationHost: View {
    let tabs: CampusRootTabs
    @Bindable var router: CampusRouter
    let chrome: CampusTabChromeState
    let timetable: TimetableModel
    let services: ServiceDirectory
    let planner: LocalPlanner
    let power: PowerModel
    let cardBalance: CardBalanceModel
    let featureStore: CampusFeatureStore
    let imported: ImportedTimetableStore
    let customCourses: CustomTimetableCourseStore
    let clock: CampusDisplayClock
    let homeAgendaCache: HomeAgendaCache
    let servicesFilter: ServicesFilterState
    let timetableFocus: TimetableFocusState
    let select: (CampusDestination) -> Void
    let showTimetable: (String) -> Void
    let openService: (CampusService) -> Void
    let openOfficial: (URL) -> Void
    let syncWidgetSnapshots: () async -> [WidgetSnapshotSource: WidgetSnapshotWriteResult]
    let onOpenUserGuide: () -> Void
    let onOpenWhatsNew: () -> Void
    let onOpenOnboarding: () -> Void
    let canHandleGuideTarget: (GuideTarget) -> Bool
    let handleGuideTarget: (GuideTarget) -> Void

    var body: some View {
        NavigationStack(path: $router.path) {
            ZStack {
                PocketBackdrop()
                CampusTabPager(tabs: tabs, router: router, chrome: chrome, onSelect: select, screen: screen)
            }
            // Keep tab visibility outside the bottom bar's animation.
            .modifier(CampusTabNavigation(tabs: tabs))
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CampusPage.self) { page in
                detail(page).toolbar(.visible, for: .navigationBar)
            }
        }
    }

    @ViewBuilder
    private func screen(_ item: CampusDestination) -> some View {
        switch item {
        case .home:
            HomeView(
                timetable: timetable,
                clock: clock,
                imported: imported,
                preferences: featureStore.preferences,
                planner: planner,
                agendaCache: homeAgendaCache,
                services: services,
                power: power,
                cardBalance: cardBalance,
                navigate: select,
                openTimetable: showTimetable,
                openAcademicCalendar: { router.push(.academicCalendar) },
                openSettings: { router.push(.settings) },
                openService: openService,
                openOfficial: openOfficial,
                openHomeSettings: { router.push(.homeSettings) },
                openLocationOnMap: { router.push(.campusMap(.timetableText($0))) },
                openCourseEval: { query, courseOnly in
                    router.push(.courseEval(CourseEvalLaunchRequest(query: query, courseOnly: courseOnly)))
                },
                onReorderModeChange: { tabs.setPagingLocked($0, reason: "home.reorder") },
                customCourses: customCourses
            )
        case .timetable:
            TimetableView(
                model: timetable,
                planner: planner,
                clock: clock,
                imported: imported,
                openAccount: { router.push(.schoolAccount) },
                focusState: timetableFocus,
                openLocationOnMap: { router.push(.campusMap(.timetableText($0))) },
                openCourseEval: { query, courseOnly in
                    router.push(.courseEval(CourseEvalLaunchRequest(query: query, courseOnly: courseOnly)))
                },
                customCourses: customCourses
            )
        case .services:
            ServicesView(
                directory: services,
                open: openService,
                filter: servicesFilter,
                onSearchFocusChange: { tabs.setPagingLocked($0, reason: "services.search") }
            )
        case .dining:
            DiningView(model: featureStore.dining(), isRootTab: true)
        case .focus:
            FocusView(model: planner, clock: clock)
        }
    }

    @ViewBuilder
    private func detail(_ page: CampusPage) -> some View {
        switch page {
        case .settings:
            SettingsView(
                timetable: timetable,
                preferences: featureStore.preferences,
                setPreferredCampus: featureStore.setPreferredCampus,
                openAccount: { router.push(.schoolAccount) },
                syncWidgetSnapshots: syncWidgetSnapshots,
                onOpenUserGuide: onOpenUserGuide,
                onOpenWhatsNew: onOpenWhatsNew,
                onOpenOnboarding: onOpenOnboarding,
                communityAuth: featureStore.communityAuth(),
                tabs: tabs
            )
        case .homeSettings:
            HomeSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .widgets:
            WidgetSettingsView(syncSnapshots: syncWidgetSnapshots)
        case .about:
            AboutSettingsView(
                onOpenUserGuide: onOpenUserGuide,
                onOpenWhatsNew: onOpenWhatsNew,
                onOpenOnboarding: onOpenOnboarding
            )
        case .userGuide:
            UserGuideScreen(
                categories: GuideEdition.manualCategories,
                canNavigate: canHandleGuideTarget,
                onAction: handleGuideTarget,
                onOpenWhatsNew: onOpenWhatsNew,
                onOpenOnboarding: onOpenOnboarding
            )
        case .schoolAccount:
            SchoolAccountView(timetable: timetable)
        case .grades:
            EditionViews.grades(
                model: featureStore.grades(),
                target: featureStore.curriculumTarget(),
                openCurriculum: { router.push(.curriculum) },
                open: openOfficial
            )
        case .classrooms:
            ClassroomView(model: featureStore.classrooms())
        case .directory:
            DirectoryView(
                preferredCampus: featureStore.preferences.preferredCampus,
                openMapTarget: { campus, placeID, name in
                    router.push(.campusMap(.exact(campus: campus, placeId: placeID, label: name)))
                },
                openCourseEval: { query, courseOnly in
                    router.push(.courseEval(CourseEvalLaunchRequest(query: query, courseOnly: courseOnly)))
                }
            )
        case .campusMap(let request):
            CampusMapView(preferredCampus: featureStore.preferences.preferredCampus, initialRequest: request)
        case .floorPlan:
            FloorPlanView()
        case .academicCalendar:
            AcademicCalendarView(open: openOfficial)
        case .curriculum:
            CurriculumView(
                grades: featureStore.grades(),
                curriculumTarget: featureStore.curriculumTarget(),
                openGrades: { router.push(.grades) },
                openCourseEval: { query, courseOnly in
                    router.push(.courseEval(CourseEvalLaunchRequest(query: query, courseOnly: courseOnly)))
                }
            )
        case .sportsVenue(let venue):
            SportsVenueView(venue: venue)
        case .library:
            EditionViews.library(model: featureStore.library(), chaoxing: featureStore.chaoxing(), open: openOfficial)
        case .power(let campus):
            EditionViews.power(model: power, campus: campus, open: openOfficial)
        case .eStation:
            EditionViews.station(openAccount: { router.push(.schoolAccount) }, open: openOfficial)
        case .jwxtExams:
            EditionViews.exams(open: openOfficial)
        case .shiguang:
            EditionViews.shiguang(open: openOfficial)
        case .cardBalance:
            EditionViews.card(model: cardBalance, openAccount: { router.push(.schoolAccount) }, open: openOfficial)
        case .lostFound:
            LostFoundView(model: featureStore.lostFound())
        case .dining:
            DiningView(model: featureStore.dining(), isRootTab: false)
        case .courseEval(let request):
            CourseEvalView(
                model: featureStore.courseEval(),
                initialQuery: request?.query,
                initialCourseOnly: request?.courseOnly ?? false
            )
        case .learningPlatforms:
            LearningPlatformsView(directory: services, open: openService)
        }
    }
}

private struct CampusDockOverlay: View {
    let tabs: CampusRootTabs
    let router: CampusRouter
    let chrome: CampusTabChromeState
    let select: (CampusDestination) -> Void

    var body: some View {
        if router.atRoot {
            CampusTabBar(tabs: tabs, chrome: chrome, select: select)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
}

private struct RootTintModifier: ViewModifier {
    @Environment(\.appearance) private var appearance

    func body(content: Content) -> some View {
        content.tint(appearance.resolvedAccentColor)
    }
}

private struct CampusDeepLinkLifecycle: ViewModifier {
    @Environment(SchoolAccountModel.self) private var schoolAccount
    let timetable: TimetableModel
    let imported: ImportedTimetableStore
    let planner: LocalPlanner
    let onImportedRestored: () -> Void
    let onAccountStatusChanged: (SchoolAccountModel.Status, SchoolAccountModel.Status) -> Void
    let onCampusIndexReady: () -> Void
    let onPlannerRestored: () -> Void

    private var campusIndexIsPending: Bool {
        switch timetable.index {
        case .idle, .loading: true
        case .ready, .failed: false
        }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: imported.hasRestored) { _, restored in
                if restored { onImportedRestored() }
            }
            .onChange(of: schoolAccount.status) { old, status in
                onAccountStatusChanged(old, status)
            }
            .onChange(of: campusIndexIsPending) { _, pending in
                if !pending { onCampusIndexReady() }
            }
            .onChange(of: planner.hasRestored) { _, restored in
                if restored { onPlannerRestored() }
            }
    }
}

private struct WidgetTodoModalPresenter: ViewModifier {
    let planner: LocalPlanner
    @Bindable var modalState: WidgetTodoModalState

    func body(content: Content) -> some View {
        content.sheet(item: $modalState.modal) { modal in
            switch modal {
            case .list(let day):
                PlannerAgendaSheet(planner: planner, day: day, initialTodos: true)
            case .editor(let state):
                PlannerEditor(model: planner, state: state)
                    .environment(\.calendar, CampusClock.calendar)
                    .environment(\.timeZone, CampusClock.timeZone)
            }
        }
    }
}

private struct RootLoginPresenter: ViewModifier {
    let timetable: TimetableModel

    private var loginSheet: Binding<SchoolLogin?> {
        Binding(get: { timetable.login }, set: { attempt in
            if attempt == nil { Task { await timetable.cancelLogin() } }
        })
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: loginSheet) { attempt in
                SchoolLoginView(attempt: attempt, timetable: timetable)
                    .interactiveDismissDisabled()
            }
    }
}

private struct RootBackgroundCoordinator: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.homePreferences) private var homePreferences
    @Environment(SchoolAccountModel.self) private var schoolAccount
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("timetable.showImported") private var showImported = false
    @State private var firstFramePresented = false

    let browser: OfficialBrowserPresenter
    let clock: CampusDisplayClock
    let timetable: TimetableModel
    let planner: LocalPlanner
    let power: PowerModel
    let cardBalance: CardBalanceModel
    let featureStore: CampusFeatureStore
    let imported: ImportedTimetableStore
    let customCourses: CustomTimetableCourseStore
    let widgetBridge: TimetableWidgetBridge
    let cardWidgetBridge: CardBalanceWidgetBridge
    let powerWidgetBridge: PowerWidgetBridge
    let todoWidgetBridge: TodoWidgetBridge
    let isOnHomeRoot: () -> Bool
    let initialImportedWeek: (SchoolIndex) -> WeekSelection?
    let onIdlePrewarm: @MainActor () -> Void
    let onWeekActionsReady: () -> Void
    let onClearPendingJump: () -> Void
    let syncWidgets: (Date, Bool) async -> WidgetSnapshotWriteResult

    private var powerWidgetCampus: CampusChoice {
        EditionViews.online ? featureStore.preferences.preferredCampus : .tangdaowan
    }

    private var widgetSyncTrigger: String {
        "\(planner.hasRestored)|\(showImported)|\(timetable.cacheRevision)|\(timetable.session.description)|\(imported.hasRestored)|\(imported.revision)|\(customCourses.hasRestored)|\(customCourses.revision)|\(planner.savedItemsRevision)|\(appearance.palette.rawValue)|\(schoolAccount.revision)|\(schoolAccount.isChanging)"
    }

    private var cardWidgetSyncTrigger: String {
        let fetched = cardBalance.snapshot.map { Int64($0.fetchedAt.timeIntervalSince1970 * 1000) } ?? -1
        let total = cardBalance.snapshot?.totalCents ?? -1
        return "\(String(describing: cardBalance.gate))|\(cardBalance.busy)|\(cardBalance.hasSettledCache)|\(fetched)|\(total)|\(cardBalance.history.count)|\(schoolAccount.revision)|\(schoolAccount.isChanging)"
    }

    private var powerWidgetSyncTrigger: String {
        let reading = power.entry(for: powerWidgetCampus)
        let recorded = reading.map { Int64($0.recordedAt.timeIntervalSince1970 * 1000) } ?? -1
        return "\(powerWidgetCampus)|\(power.hasRestored)|\(reading?.building ?? "")|\(reading?.room ?? "")|\(reading?.kwh ?? "")|\(recorded)|\(reading?.isQueried ?? false)"
    }

    private var todoWidgetSyncTrigger: String {
        "\(planner.hasRestored)|\(planner.savedItemsRevision)|\(planner.storageIssue != nil)"
    }

    private var canRefreshHomeAccounts: Bool {
        EditionViews.online && scenePhase == .active && isOnHomeRoot() &&
            homePreferences.isModuleVisible(.campusOverview) &&
            schoolAccount.hasSavedAccount && !schoolAccount.isChanging
    }

    private var homeBalanceRefreshTrigger: Int? {
        canRefreshHomeAccounts && cardBalance.hasSettledCache && !cardBalance.readingCache ? schoolAccount.revision : nil
    }

    private var homePowerRefreshTrigger: Int? {
        canRefreshHomeAccounts && featureStore.preferences.preferredCampus == .tangdaowan &&
            power.hasRestored && !power.readingCache
            ? schoolAccount.revision : nil
    }

    var body: some View {
        OfficialBrowserAnchor(presenter: browser) { firstFramePresented = true }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task {
                schoolAccount.restore()
                if schoolAccount.cleanupRequired {
                    _ = await schoolAccount.recoverPendingCleanup(timetable: timetable)
                }
                restoreAccountDetails()
                await timetable.restore()
            }
            .task {
                await appearance.restoreCustomBackgrounds()
            }
            .task { await imported.restoreAsync(initialWeek: initialImportedWeek) }
            .task { await customCourses.restoreAsync() }
            .task(id: firstFramePresented, priority: .utility) {
                guard firstFramePresented else { return }
                restoreAccountDetails()
                if planner.canEdit && planner.hasSavedAgenda { TaskReminders.refresh(items: planner.allItems) }
                await diagnostics.restore()
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                onIdlePrewarm()
            }
            .onChange(of: planner.hasRestored) { _, restored in
                if restored, firstFramePresented, planner.canEdit, planner.hasSavedAgenda { TaskReminders.refresh(items: planner.allItems) }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await clock.run()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                clock.update(.now)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await power.restore()
            }
            .task(id: "\(scenePhase)|\(schoolAccount.status)|\(schoolAccount.revision)|\(schoolAccount.isChanging)|\(schoolAccount.cleanupRequired)") {
                guard scenePhase == .active else { return }
                await cardBalance.restore(account: schoolAccount)
            }
            .task(id: homeBalanceRefreshTrigger) {
                guard homeBalanceRefreshTrigger != nil else { return }
                await cardBalance.refreshHomeIfStale(account: schoolAccount)
            }
            .task(id: homePowerRefreshTrigger) {
                guard homePowerRefreshTrigger != nil else { return }
                await power.refreshHomeIfStale(account: schoolAccount)
            }
            .task(id: firstFramePresented ? widgetSyncTrigger : nil, priority: .utility) {
                if firstFramePresented { _ = await syncWidgets(.now, false) }
            }
            .task(id: firstFramePresented ? cardWidgetSyncTrigger : nil, priority: .utility) {
                if firstFramePresented { await syncCardWidget() }
            }
            .task(id: firstFramePresented ? powerWidgetSyncTrigger : nil, priority: .utility) {
                if firstFramePresented { await syncPowerWidget() }
            }
            .task(id: firstFramePresented ? todoWidgetSyncTrigger : nil, priority: .utility) {
                if firstFramePresented { await syncTodoWidget() }
            }
            .task(id: scenePhase == .active ? planner.timer?.deadline : nil) {
                guard scenePhase == .active, let deadline = planner.timer?.deadline else { return }
                let delay = deadline.timeIntervalSinceNow
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled else { return }
                planner.reconcile()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active || phase == .background else { return }
                if phase == .background {
                    if planner.isWriting { PlannerBackgroundSave.finishWrites(for: planner) }
                    guard firstFramePresented else { return }
                    Task {
                        _ = await planner.flushPendingWrites()
                        await syncCardWidget()
                        await syncPowerWidget()
                        await syncTodoWidget()
                        _ = await syncWidgets(.now, false)
                    }
                    return
                }
                schoolAccount.restore()
                restoreAccountDetails()
                planner.reconcile()
                if firstFramePresented {
                    if planner.canEdit && planner.hasSavedAgenda { TaskReminders.refresh(items: planner.allItems) }
                }
                Task {
                    if firstFramePresented { await syncTodoWidget() }
                    if schoolAccount.cleanupRequired {
                        _ = await schoolAccount.recoverPendingCleanup(timetable: timetable)
                        restoreAccountDetails()
                    }
                    await timetable.loadToday(on: CampusClock.day(.now))
                    if firstFramePresented { _ = await syncWidgets(.now, false) }
                }
            }
            .onChange(of: schoolAccount.revision) { _, revision in
                featureStore.handleAccountRevisionChange(revision)
                restoreAccountDetails()
            }
            .onChange(of: timetable.allowsWeekActions) { _, available in
                if available { onWeekActionsReady() }
            }
            .onChange(of: showImported) { _, _ in onClearPendingJump() }
    }

    private func restoreAccountDetails() {
        guard firstFramePresented else { return }
        featureStore.restoreLoadedAccountDetails(account: schoolAccount)
    }

    private func syncCardWidget() async {
        await cardWidgetBridge.sync(cardBalance: cardBalance, account: schoolAccount)
    }

    private func syncPowerWidget() async {
        await powerWidgetBridge.sync(power: power, campus: powerWidgetCampus)
    }

    private func syncTodoWidget() async {
        await todoWidgetBridge.sync(planner: planner)
    }
}

@MainActor
private final class PlannerBackgroundSave {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    static func finishWrites(for planner: LocalPlanner) {
        let save = PlannerBackgroundSave()
        save.identifier = UIApplication.shared.beginBackgroundTask(withName: "Save planner") {
            Task { @MainActor in save.end() }
        }
        Task {
            _ = await planner.flushPendingWrites()
            save.end()
        }
    }

    private func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
