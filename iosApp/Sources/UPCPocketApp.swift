import SwiftUI
import UIKit
import UPCPocketKit

@main
@MainActor
struct UPCPocketApp: App {
    @State private var timetable: TimetableModel
    @State private var schoolAccount: SchoolAccountModel
    @State private var classrooms = ClassroomModel(service: SchoolKitService())
    @State private var services = ServiceDirectory()
    @State private var planner = LocalPlanner(focusNotifications: .live, backgroundFileStorage: true)
    @State private var imported: ImportedTimetableStore

    @State private var power: PowerModel
    @State private var library = LibraryModel()
    @State private var chaoxing: ChaoxingModel
    @State private var cardBalance: CardBalanceModel
    @State private var grades: GradesModel
    @State private var curriculumTarget: CurriculumTargetStore
    @State private var appearance: AppearanceModel
    @State private var homePreferences = HomePreferencesModel()
    @State private var diagnostics: DiagnosticSettingsModel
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
        let seat = ChaoxingModel()
        let gradesModel = GradesModel(snapshotStore: GradesSnapshotStore(), diagnostics: diagnosticsModel)
        let powerModel = PowerModel(diagnostics: diagnosticsModel)
        let targetStore = CurriculumTargetStore()
        let coordinator = AccountCleanupCoordinator(
            signOutChaoxing: { seat.signOut() },
            clearCardBalance: { try await balance.clearForAccountChange() },
            clearGrades: { try await gradesModel.clearForAccountChange() },
            clearCurriculumTarget: { try targetStore.clearForAccountChange() },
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
        _chaoxing = State(initialValue: seat)
        _grades = State(initialValue: gradesModel)
        _power = State(initialValue: powerModel)
        _curriculumTarget = State(initialValue: targetStore)
    }

    var body: some Scene {
        WindowGroup {
            CampusRootView(timetable: timetable, classrooms: classrooms, services: services, planner: planner,
                           power: power, library: library, chaoxing: chaoxing, cardBalance: cardBalance,
                           grades: grades, curriculumTarget: curriculumTarget, imported: imported,
                           widgetBridge: widgetBridge, cardWidgetBridge: cardWidgetBridge,
                           powerWidgetBridge: powerWidgetBridge, todoWidgetBridge: todoWidgetBridge)
                .environment(\.appearance, appearance)
                .environment(\.homePreferences, homePreferences)
                .environment(\.diagnostics, diagnostics)
                .environment(schoolAccount)
                .modifier(AppearanceTextSizeModifier(preference: appearance.textSize))
                .preferredColorScheme(appearance.mode.colorScheme)
        }
    }
}

enum CampusDestination: String, CaseIterable, Identifiable {
    case home, timetable, services, focus

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .timetable: "课表"
        case .services: "服务"
        case .focus: "专注"
        }
    }

    var navigationTitle: String {
        switch self {
        case .services: "校园服务"
        case .focus: ""
        default: title
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .timetable: "calendar"
        case .services: "square.grid.3x3"
        case .focus: "timer"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .timetable: "calendar"
        case .services: "square.grid.3x3.fill"
        case .focus: "timer"
        }
    }
}

private enum CampusPage: Hashable {
    case settings, homeSettings, schoolAccount, classrooms, directory, floorPlan, curriculum, academicCalendar
    case campusMap(CampusMapRequest?)
    case sportsVenue(SportsVenue), library, power(CampusChoice), learningPlatforms
    case grades, eStation, jwxtExams, shiguang
    case cardBalance
}

private enum WidgetTodoModal: Identifiable {
    case list(day: String)
    case editor(PlannerEditorState)

    var id: String {
        switch self {
        case .list(let day): "list-\(day)"
        case .editor(let state): "editor-\(state.id.uuidString)"
        }
    }
}

struct CampusRootView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.homePreferences) private var homePreferences
    @Environment(SchoolAccountModel.self) private var schoolAccount
    let timetable: TimetableModel
    let classrooms: ClassroomModel
    let services: ServiceDirectory
    let planner: LocalPlanner
    let power: PowerModel
    let library: LibraryModel
    let chaoxing: ChaoxingModel
    let cardBalance: CardBalanceModel
    let grades: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let imported: ImportedTimetableStore
    let widgetBridge: TimetableWidgetBridge
    let cardWidgetBridge: CardBalanceWidgetBridge
    let powerWidgetBridge: PowerWidgetBridge
    let todoWidgetBridge: TodoWidgetBridge

    @State private var homeAgendaCache = HomeAgendaCache()
    @AppStorage("timetable.showImported") private var showImported = false
    @State private var tabs = CampusRootTabs()
    private var destination: CampusDestination { tabs.selection }
    @State private var clock = CampusDisplayClock()
    @State private var path: [CampusPage] = []
    @State private var browser = OfficialBrowserPresenter()
    @State private var timetableDay: String?
    @State private var pendingLink = PendingWidgetLink.none
    @State private var weekRequest = 0
    @State private var serviceCategory: ServiceCategory = .all
    @State private var serviceQuery = ""
    @State private var widgetTodoModal: WidgetTodoModal?

    private var campusIndexIsPending: Bool {
        switch timetable.index {
        case .idle, .loading: true
        case .ready, .failed: false
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            stack
                .contentMargins(.bottom, path.isEmpty ? 84 : 0, for: .scrollContent)
                .contentMargins(.bottom, path.isEmpty ? 84 : 0, for: .scrollIndicators)
            if path.isEmpty {
                CampusTabBar(selection: destination, select: select)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        .safeAreaInset(edge: .top) {
            ReminderReopenFeedback(model: planner).padding(.horizontal)
        }
        .onChange(of: imported.hasRestored) { _, restored in
            guard restored, case .imported = pendingLink else { return }
            // A different window or an explicit import can finish the first load.
            if let index = imported.index, let week = pendingImportedWeek(in: index) {
                imported.select(week)
            }
            pendingLink = .none
        }
        .onChange(of: schoolAccount.status) { old, status in
            guard old == .loading, status != .loading,
                  let day = pendingLink.takeAccountDay(
                    viewingCampus: destination == .timetable && !showImported, focusedDay: timetableDay
                  ), !schoolAccount.isChanging, !schoolAccount.cleanupRequired else { return }
            showTimetable(on: day)
        }
        .onChange(of: campusIndexIsPending) { _, pending in
            if !pending { handleWeekActionsReady() }
        }
        .background {
            RootBackgroundCoordinator(
                browser: browser,
                clock: clock,
                timetable: timetable,
                classrooms: classrooms,
                planner: planner,
                power: power,
                chaoxing: chaoxing,
                cardBalance: cardBalance,
                grades: grades,
                curriculumTarget: curriculumTarget,
                imported: imported,
                widgetBridge: widgetBridge,
                cardWidgetBridge: cardWidgetBridge,
                powerWidgetBridge: powerWidgetBridge,
                todoWidgetBridge: todoWidgetBridge,
                isOnHomeRoot: destination == .home && path.isEmpty,
                initialImportedWeek: pendingImportedWeek,
                onWeekActionsReady: handleWeekActionsReady,
                onClearPendingJump: clearPendingWeek,
                syncWidgets: { now, force in await syncWidgets(now: now, force: force) }
            )
        }
        .tint(appearance.resolvedAccentColor)
        .onOpenURL(perform: handleDeepLink)
        .onChange(of: planner.hasRestored) { _, restored in
            if restored, let link = pendingLink.takeTodo() { open(link) }
        }
        .sheet(item: $widgetTodoModal) { modal in
            switch modal {
            case .list(let day):
                PlannerAgendaSheet(planner: planner, day: day, initialTodos: true)
            case .editor(let state):
                PlannerEditor(model: planner, state: state)
                    .environment(\.calendar, CampusClock.calendar)
                    .environment(\.timeZone, CampusClock.timeZone)
            }
        }
        .modifier(RootLoginPresenter(timetable: timetable))
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            ZStack {
                PocketBackdrop()
                CampusTabPages(tabs: tabs, atRoot: path.isEmpty, screen: screen)
            }
            // Keep tab visibility outside the bottom bar's animation.
            .animation(nil, value: destination)
            .navigationTitle(destination.navigationTitle)
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CampusPage.self) { page in
                detail(page).toolbar(.visible, for: .navigationBar)
            }
        }
    }

    @ViewBuilder
    private func detail(_ page: CampusPage) -> some View {
        switch page {
        case .settings:
            SettingsView(timetable: timetable, classrooms: classrooms,
                         openAccount: { path.append(.schoolAccount) }, syncWidgetSnapshots: syncWidgetSnapshots)
        case .homeSettings:
            HomeSettingsView()
        case .schoolAccount:
            SchoolAccountView(timetable: timetable)
        case .grades:
            EditionViews.grades(model: grades, target: curriculumTarget,
                openCurriculum: { path.append(.curriculum) }, open: { browser.open($0) })
        case .classrooms:
            ClassroomView(model: classrooms)
        case .directory:
            DirectoryView(preferredCampus: classrooms.preferredCampus) { campus, placeID, name in
                openCampusMap(.exact(campus: campus, placeId: placeID, label: name))
            }
        case .campusMap(let request):
            CampusMapView(preferredCampus: classrooms.preferredCampus, initialRequest: request)
        case .floorPlan:
            FloorPlanView()
        case .academicCalendar:
            AcademicCalendarView { browser.open($0) }
        case .curriculum:
            CurriculumView(
                grades: grades,
                curriculumTarget: curriculumTarget,
                openGrades: { path.append(.grades) }
            )
        case .sportsVenue(let venue):
            SportsVenueView(venue: venue)
        case .library:
            EditionViews.library(model: library, chaoxing: chaoxing, open: { browser.open($0) })
        case .power(let campus):
            EditionViews.power(model: power, campus: campus, open: { browser.open($0) })
        case .eStation:
            EditionViews.station(openAccount: { path.append(.schoolAccount) }, open: { browser.open($0) })
        case .jwxtExams:
            EditionViews.exams(open: { browser.open($0) })
        case .shiguang:
            EditionViews.shiguang(open: { browser.open($0) })
        case .cardBalance:
            EditionViews.card(model: cardBalance, openAccount: { path.append(.schoolAccount) }, open: { browser.open($0) })
        case .learningPlatforms:
            LearningPlatformsView(directory: services, open: openService)
        }
    }

    private var powerWidgetCampus: CampusChoice { EditionViews.online ? classrooms.preferredCampus : .tangdaowan }

    private func handleWeekActionsReady() {
        guard timetable.allowsWeekActions, !campusIndexIsPending,
              let day = pendingLink.takeCampusDay(
                viewingCampus: destination == .timetable && !showImported,
                focusedDay: timetableDay, session: timetable.sessionGeneration
              ) else { return }
        selectCampusWeek(on: day)
    }

    @ViewBuilder
    private func screen(_ item: CampusDestination) -> some View {
        switch item {
        case .home:
            HomeView(timetable: timetable, clock: clock, imported: imported, classrooms: classrooms, planner: planner, agendaCache: homeAgendaCache,
                     services: services, power: power,
                     cardBalance: cardBalance, navigate: select, openTimetable: showTimetable(on:),
                     openAcademicCalendar: { path.append(.academicCalendar) }, openSettings: { path.append(.settings) },
                     openService: openService, openOfficial: { browser.open($0) }, openHomeSettings: { path.append(.homeSettings) },
                     openLocationOnMap: { openCampusMap(.timetableText($0)) })
        case .timetable:
            TimetableView(model: timetable, planner: planner, clock: clock, imported: imported,
                          openAccount: { path.append(.schoolAccount) }, focusedDay: $timetableDay,
                          openLocationOnMap: { openCampusMap(.timetableText($0)) })
        case .services:
            ServicesView(directory: services, open: openService, category: $serviceCategory, query: $serviceQuery)
        case .focus:
            FocusView(model: planner, clock: clock)
        }
    }

    private func select(_ item: CampusDestination) {
        if case .todo = pendingLink { pendingLink = .none }
        guard destination != item else { return }
        if item != .timetable { clearPendingWeek() }
        path = []
        tabs.select(item)
    }

    private func syncWidgetSnapshots() async -> [WidgetSnapshotSource: WidgetSnapshotWriteResult] {
        let now = Date.now
        let card = await cardWidgetBridge.sync(cardBalance: cardBalance, account: schoolAccount, now: now, force: true)
        let power = await powerWidgetBridge.sync(power: power, campus: powerWidgetCampus, now: now, force: true)
        let todo = await todoWidgetBridge.sync(planner: planner, now: now, force: true)
        let timetable = await syncWidgets(now: now, force: true)
        return [.timetable: timetable, .cardBalance: card, .power: power, .todo: todo]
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
            force: force
        )
    }

    private func handleDeepLink(_ url: URL) {
        guard let link = CampusDeepLink.parse(url) else { return }
        clearPendingWeek()
        if let ready = pendingLink.receive(link, plannerReady: planner.hasRestored) { open(ready) }
    }

    private func open(_ link: CampusDeepLink) {
        switch link {
        case .timetable(let day):
            widgetTodoModal = nil
            path = []
            showTimetable(on: day)
        case .account:
            widgetTodoModal = nil
            tabs.select(.home)
            path = [.schoolAccount]
        case .cardBalance:
            widgetTodoModal = nil
            tabs.select(.home)
            path = [.cardBalance]
        case .power:
            widgetTodoModal = nil
            tabs.select(.home)
            path = [.power(powerWidgetCampus)]
        case .todo(let action):
            let today = CampusClock.day(.now)
            switch action {
            case .list:
                widgetTodoModal = .list(day: today)
            case .create:
                widgetTodoModal = planner.storageIssue == nil
                    ? .editor(PlannerEditorState(day: today, newTodo: true))
                    : .list(day: today)
            case .item(let id):
                if planner.storageIssue == nil,
                   let existing = planner.allItems.first(where: { $0.id == id }) {
                    widgetTodoModal = .editor(PlannerEditorState(item: existing, day: today))
                } else {
                    widgetTodoModal = .list(day: today)
                }
            }
        }
    }

    private func clearPendingWeek() {
        weekRequest &+= 1
        pendingLink.clearWeek()
        timetable.clearLoginJump()
    }

    private func showTimetable(on day: String) {
        timetableDay = day
        select(.timetable)
        clearPendingWeek()
        if showImported {
            if !imported.hasRestored {
                pendingLink = .imported(day)
            } else if let week = imported.index?.activeWeek(on: day), imported.selection != week {
                imported.select(week)
            }
            return
        }
        // Bind a cold-start jump to the restored account, which invalidates the initial token.
        if schoolAccount.status == .loading {
            pendingLink = .account(day)
            return
        }
        if !timetable.allowsWeekActions || campusIndexIsPending,
           let authorization = schoolAccount.authorizationToken() {
            pendingLink = .campus(day: day, authorization: authorization, session: timetable.sessionGeneration)
            timetable.setLoginJump(day: day, token: authorization)
        } else {
            selectCampusWeek(on: day)
        }
    }

    private func pendingImportedWeek(in index: SchoolIndex) -> WeekSelection? {
        guard case .imported(let day) = pendingLink else { return nil }
        return Self.restoredImportedWeek(
            pendingDay: day, focusedDay: timetableDay,
            isViewingImportedTimetable: destination == .timetable && showImported,
            index: index, current: imported.selection
        )
    }

    static func restoredImportedWeek(
        pendingDay: String?, focusedDay: String?, isViewingImportedTimetable: Bool,
        index: SchoolIndex?, current: WeekSelection?
    ) -> WeekSelection? {
        guard isViewingImportedTimetable, let pendingDay, pendingDay == focusedDay,
              let target = index?.activeWeek(on: pendingDay), target != current else { return nil }
        return target
    }

    private func selectCampusWeek(on day: String) {
        guard let authorization = schoolAccount.authorizationToken(),
              let week = timetable.index.value?.activeWeek(on: day), timetable.selection != week else { return }
        let session = timetable.sessionGeneration
        let request = weekRequest
        Task {
            guard request == weekRequest, authorization.isValid(), session == timetable.sessionGeneration,
                  destination == .timetable, !showImported, timetableDay == day else { return }
            await timetable.select(week)
        }
    }

    private func openCampusMap(_ request: CampusMapRequest) {
        path.append(.campusMap(request))
    }

    private func openService(_ service: CampusService) {
        switch service.route {
        case .grades:
            path.append(.grades)
        case .classrooms:
            path.append(.classrooms)
        case .directory:
            path.append(.directory)
        case .campusMap:
            path.append(.campusMap(nil))
        case .floorPlan:
            path.append(.floorPlan)
        case .curriculum:
            path.append(.curriculum)
        case .academicCalendar:
            path.append(.academicCalendar)
        case .sportsVenue(let venue):
            path.append(.sportsVenue(venue))
        case .library:
            path.append(.library)
        case .power(let campus):
            path.append(.power(campus))
        case .eStation:
            path.append(.eStation)
        case .jwxtExams:
            path.append(.jwxtExams)
        case .shiguang:
            path.append(.shiguang)
        case .cardBalance:
            path.append(.cardBalance)
        case .learningPlatforms:
            path.append(.learningPlatforms)
        case .web(let url):
            browser.open(url)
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
    let classrooms: ClassroomModel
    let planner: LocalPlanner
    let power: PowerModel
    let chaoxing: ChaoxingModel
    let cardBalance: CardBalanceModel
    let grades: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let imported: ImportedTimetableStore
    let widgetBridge: TimetableWidgetBridge
    let cardWidgetBridge: CardBalanceWidgetBridge
    let powerWidgetBridge: PowerWidgetBridge
    let todoWidgetBridge: TodoWidgetBridge
    let isOnHomeRoot: Bool
    let initialImportedWeek: (SchoolIndex) -> WeekSelection?
    let onWeekActionsReady: () -> Void
    let onClearPendingJump: () -> Void
    let syncWidgets: (Date, Bool) async -> WidgetSnapshotWriteResult

    private var powerWidgetCampus: CampusChoice { EditionViews.online ? classrooms.preferredCampus : .tangdaowan }

    private var widgetSyncTrigger: String {
        "\(planner.hasRestored)|\(showImported)|\(timetable.cacheRevision)|\(timetable.session.description)|\(imported.hasRestored)|\(imported.revision)|\(planner.savedItemsRevision)|\(appearance.palette.rawValue)|\(schoolAccount.revision)|\(schoolAccount.isChanging)"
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
        EditionViews.online && scenePhase == .active && isOnHomeRoot &&
            homePreferences.isModuleVisible(.campusOverview) &&
            schoolAccount.hasSavedAccount && !schoolAccount.isChanging
    }

    private var homeBalanceRefreshTrigger: Int? {
        canRefreshHomeAccounts && cardBalance.hasSettledCache && !cardBalance.readingCache ? schoolAccount.revision : nil
    }

    private var homePowerRefreshTrigger: Int? {
        canRefreshHomeAccounts && classrooms.preferredCampus == .tangdaowan && power.hasRestored && !power.readingCache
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
            .task(id: firstFramePresented, priority: .utility) {
                guard firstFramePresented else { return }
                restoreAccountDetails()
                if planner.canEdit && planner.hasSavedAgenda { TaskReminders.refresh(items: planner.allItems) }
                await diagnostics.restore()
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
                chaoxing.handleAccountRevisionChange(revision)
                restoreAccountDetails()
            }
            .onChange(of: timetable.allowsWeekActions) { _, available in
                if available { onWeekActionsReady() }
            }
            .onChange(of: showImported) { _, _ in onClearPendingJump() }
    }

    private func restoreAccountDetails() {
        guard firstFramePresented else { return }
        grades.restore(account: schoolAccount)
        curriculumTarget.restore(account: schoolAccount)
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
