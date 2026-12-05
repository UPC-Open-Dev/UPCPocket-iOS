import SwiftUI
import UPCPocketKit

@main
@MainActor
struct UPCPocketApp: App {
    @State private var timetable = TimetableModel(service: SchoolKitService())
    @State private var schoolAccount = SchoolAccountModel()
    @State private var classrooms = ClassroomModel(service: SchoolKitService())
    @State private var services = ServiceDirectory()
    @State private var planner = LocalPlanner()
    @State private var imported = ImportedTimetableStore()

    init() { TaskReminders.installPresenter() }
    @State private var power = PowerModel()
    @State private var library = LibraryModel()
    @State private var appearance = AppearanceModel()

    var body: some Scene {
        WindowGroup {
            CampusRootView(timetable: timetable, classrooms: classrooms, services: services, planner: planner,
                           power: power, library: library, imported: imported)
                .environment(\.appearance, appearance)
                .environment(schoolAccount)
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

    var icon: String {
        switch self {
        case .home: "house"
        case .timetable: "calendar"
        case .services: "square.grid.2x2"
        case .focus: "timer"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .timetable: "calendar"
        case .services: "square.grid.2x2.fill"
        case .focus: "timer"
        }
    }
}

private enum CampusPage: Hashable {
    case settings, classrooms, directory, campusMap, floorPlan, curriculum, sportsVenue(SportsVenue), library, power(URL)
    case grades, eStation
}

struct CampusRootView: View {
    @Environment(\.appearance) private var appearance
    @Environment(SchoolAccountModel.self) private var schoolAccount
    let timetable: TimetableModel
    let classrooms: ClassroomModel
    let services: ServiceDirectory
    let planner: LocalPlanner
    let power: PowerModel
    let library: LibraryModel
    let imported: ImportedTimetableStore

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var destination: CampusDestination = .home
    @State private var path: [CampusPage] = []
    @State private var browser = OfficialBrowserPresenter()
    @State private var timetableDay: String?
    @State private var serviceCategory: ServiceCategory = .all
    @State private var serviceQuery = ""

    var body: some View {
        GeometryReader { geometry in
            let usesSidebar = horizontalSizeClass == .regular && geometry.size.width >= 760
            HStack(spacing: 0) {
                if usesSidebar {
                    CampusSidebar(selection: destination, select: select)
                        .frame(width: 196)
                    Divider()
                }
                stack.safeAreaInset(edge: .bottom, spacing: 0) {
                    if !usesSidebar && path.isEmpty {
                        CampusTabBar(selection: destination, select: select)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 4)
                    }
                }
            }
        }
        .safeAreaInset(edge: .top) {
            ReminderReopenFeedback(model: planner).padding(.horizontal)
        }
        .background { OfficialBrowserAnchor(presenter: browser).frame(width: 0, height: 0).accessibilityHidden(true) }
        .tint(appearance.accent.color)
        .task { schoolAccount.restore(); await timetable.restore() }
        .task {
            imported.restore()
            if planner.storageIssue == nil { TaskReminders.refresh(items: planner.allItems) }
        }
        .task { await power.restore() }
        .task(id: planner.timer?.deadline) {
            guard let deadline = planner.timer?.deadline else { return }
            let delay = deadline.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            planner.reconcile()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            schoolAccount.restore()
            planner.reconcile()
            if planner.storageIssue == nil { TaskReminders.refresh(items: planner.allItems) }
            Task { await timetable.loadToday(on: CampusClock.day(.now)) }
        }
        .sheet(item: loginSheet) { attempt in
            SchoolLoginView(attempt: attempt, timetable: timetable)
                .interactiveDismissDisabled()
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            screen(destination)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: CampusPage.self) { page in
                    switch page {
                    case .settings:
                        SettingsView(timetable: timetable, classrooms: classrooms)
                    case .grades:
                        GradesView { browser.open(URL(string: CampusGuideBridge.shared.academicScores)!) }
                    case .classrooms:
                        ClassroomView(model: classrooms)
                    case .directory:
                        DirectoryView(preferredCampus: classrooms.preferredCampus)
                    case .campusMap:
                        CampusMapView(preferredCampus: classrooms.preferredCampus)
                    case .floorPlan:
                        FloorPlanView()
                    case .curriculum:
                        CurriculumView()
                    case .sportsVenue(let venue):
                        SportsVenueView(venue: venue)
                    case .library:
                        LibraryBranchesView(model: library) { browser.open($0) }
                    case .power(let portal):
                        PowerView(model: power, officialURL: portal) { browser.open(portal) }
                    case .eStation:
                        EStationView { url in browser.open(url) }
                    }
                }
        }
    }

    private var loginSheet: Binding<SchoolLogin?> {
        Binding(get: { timetable.login }, set: { attempt in
            if attempt == nil { Task { await timetable.cancelLogin() } }
        })
    }

    @ViewBuilder
    private func screen(_ item: CampusDestination) -> some View {
        switch item {
        case .home:
            HomeView(timetable: timetable, imported: imported, classrooms: classrooms, planner: planner, services: services, power: power,
                     navigate: select, openSettings: { path.append(.settings) }, openService: openService,
                     openClassrooms: { path.append(.classrooms) }, openDirectory: { path.append(.directory) })
        case .timetable:
            TimetableView(model: timetable, planner: planner, imported: imported, focusedDay: $timetableDay)
        case .services:
            ServicesView(directory: services, open: openService, category: $serviceCategory, query: $serviceQuery)
        case .focus:
            FocusView(model: planner)
        }
    }

    private func select(_ item: CampusDestination) {
        guard destination != item else { return }
        path = []
        destination = item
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
            path.append(.campusMap)
        case .floorPlan:
            path.append(.floorPlan)
        case .curriculum:
            path.append(.curriculum)
        case .sportsVenue(let venue):
            path.append(.sportsVenue(venue))
        case .library:
            path.append(.library)
        case .power(let portal):
            path.append(.power(portal))
        case .eStation:
            path.append(.eStation)
        case .web(let url):
            browser.open(url)
        }
    }
}

private struct CampusSidebar: View {
    @Environment(\.appearance) private var appearance
    let selection: CampusDestination
    let select: (CampusDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                PocketIconBadge(icon: "graduationcap.fill", size: 34)
                Text("UPCPocket").font(.headline).accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 14)
            VStack(spacing: 9) {
                ForEach(CampusDestination.allCases) { item in
                    let selected = selection == item
                    Button {
                        select(item)
                    } label: {
                        Label(item.title, systemImage: selected ? item.selectedIcon : item.icon)
                            .font(.body.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? appearance.accent.color : Color.primary)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                            .background(selected ? appearance.accent.color.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 13))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .modifier(PocketSurface(shape: RoundedRectangle(cornerRadius: 18), fallback: .clear))
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .background { PocketBackdrop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }
}

private struct CampusTabBar: View {
    @Environment(\.appearance) private var appearance
    let selection: CampusDestination
    let select: (CampusDestination) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(CampusDestination.allCases) { item in
                let selected = selection == item
                Button {
                    select(item)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: selected ? item.selectedIcon : item.icon)
                            .font(.system(size: 19, weight: selected ? .semibold : .medium))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? .white : Color.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(selected ? appearance.accent.selection : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .frame(maxWidth: 480)
        .modifier(PocketSurface(shape: Capsule()))
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08)) }
        .shadow(color: .black.opacity(0.16), radius: 16, x: 0, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
    }
}
