import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class HomeAgendaCache {
    fileprivate struct Key: Equatable {
        let day: String
        let today: String
        let week: UUID?
        let todayWeek: UUID?
        let importedRevision: Int?
        let itemsRevision: Int
        let customRevision: Int
    }

    fileprivate var previousToday: String?
    fileprivate var entry: (key: Key, presentation: HomeAgendaPresentation)?
}

private struct HomeTimetableRefresh: ViewModifier {
    @Environment(\.isTabActive) private var active
    let timetable: TimetableModel
    let today: String
    let day: String
    let useImported: Bool

    func body(content: Content) -> some View {
        content
            .task(id: active ? today : nil) {
                if active { await timetable.loadToday(on: today) }
            }
            .task(id: active && !useImported ? "\(day)|\(timetable.cacheRevision)|\(timetable.session.description)" : nil) {
                if active && !useImported { await timetable.loadHome(on: day) }
            }
    }
}

struct HomeView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.homeworkStore) private var homeworkStore
    @Environment(SchoolAccountModel.self) private var schoolAccount
    @Environment(\.homePreferences) private var homePreferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let timetable: TimetableModel
    let clock: CampusDisplayClock
    let imported: ImportedTimetableStore
    @AppStorage("timetable.showImported") private var showImported = false
    private var useImported: Bool { showImported }
    let preferences: CampusPreferenceStore
    let planner: LocalPlanner
    let agendaCache: HomeAgendaCache
    let services: ServiceDirectory
    let power: PowerModel
    let cardBalance: CardBalanceModel
    let navigate: (CampusDestination) -> Void
    let openTimetable: (String) -> Void
    let openAcademicCalendar: () -> Void
    let openSettings: () -> Void
    let openService: (CampusService) -> Void
    let openOfficial: (URL) -> Void
    var openHomeSettings: () -> Void = {}
    var openLocationOnMap: ((String) -> Void)? = nil
    var openCourseEval: ((String, Bool) -> Void)? = nil
    var onReorderModeChange: (Bool) -> Void = { _ in }
    var customCourses: CustomTimetableCourseStore = .inMemory()

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var courseDetail: CourseMeeting?
    @State private var agendaDay: HomeAgendaDay?
    @State private var homeworkEditor: LearningAssignmentEditorState?
    @State private var plannerEditorHost = HomePlannerEditorHost()
    @SceneStorage("home.selectedDay") private var selectedDay: String?
    @AppStorage("home.overviewMasked") private var overviewMasked = false
    @State private var poemSalt = 0
    @State private var isReorderingModules = false
    @State private var draggingModule: HomeModuleID?
    @State private var dropTargetModule: HomeModuleID?

    var body: some View {
        let day = clock.day
        let visibleModules = homePreferences.visibleModules
        GeometryReader { geometry in
            let topInset = geometry.safeAreaInsets.top
            PageScroll(maxWidth: .infinity, horizontalPadding: 0, verticalPadding: 0, isRootTab: true) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    hero(period: clock.period, today: day, topInset: topInset)
                    if visibleModules.isEmpty {
                        moduleColumn {
                            StatePanel(
                                title: "首页模块已全部隐藏",
                                detail: "可在「首页设置」中重新启用今日日程、校园账户、常用服务或教学周模块。",
                                icon: "slider.horizontal.3",
                                actionLabel: "管理首页模块",
                                action: openHomeSettings
                            )
                        }
                    } else {
                        ForEach(visibleModules) { module in
                            moduleColumn {
                                moduleSection(module, day: day, visibleCount: visibleModules.count)
                            }
                        }
                    }
                }
                .padding(.bottom, 20)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .modifier(HomeTimetableRefresh(timetable: timetable, today: day, day: selectedDay ?? day, useImported: useImported))
        .onChange(of: day, initial: true) { _, newDay in
            let previous = agendaCache.previousToday
            agendaCache.previousToday = newDay
            if selectedDay != newDay,
               selectedDay == previous || !HomeDateWindow.days(containing: newDay).contains(selectedDay ?? "") {
                selectedDay = newDay
            }
            if previous != newDay { courseDetail = nil }
        }
        .onChange(of: selectedDay) { _, _ in courseDetail = nil }
        .onChange(of: showImported) { _, _ in courseDetail = nil }
        .onChange(of: imported.revision) { _, _ in courseDetail = nil }
        .onChange(of: timetable.cacheRevision) { _, _ in courseDetail = nil }
        .onChange(of: homePreferences.moduleReorderEnabled) { _, enabled in
            if !enabled {
                isReorderingModules = false
                draggingModule = nil
                dropTargetModule = nil
            }
        }
        .onChange(of: isReorderingModules, initial: true) { _, reordering in
            if !reordering {
                draggingModule = nil
                dropTargetModule = nil
            }
            onReorderModeChange(reordering)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                draggingModule = nil
                dropTargetModule = nil
            }
        }
        .sheet(item: $agendaDay) { selection in
            PlannerAgendaSheet(planner: planner, day: selection.day, initialTodos: selection.initialTodos)
        }
        .sheet(item: $homeworkEditor) { state in
            LearningAssignmentEditorSheet(
                store: homeworkStore,
                state: state,
                onDeleted: { deleted in
                    toastCenter.showUndo("已删除作业「\(deleted.item.title)」") {
                        _ = homeworkStore.restoreDeleted(deleted)
                    }
                }
            )
        }
        .modifier(HomePlannerEditorPresenter(planner: planner, host: plannerEditorHost))
        .sheet(item: $courseDetail) { course in
            CourseDetailView(
                course: course,
                time: timetable.time(for: course),
                onOpenMap: openLocationOnMap.map { handler in
                    { location in
                        courseDetail = nil
                        handler(location)
                    }
                },
                onOpenCourseEval: openCourseEval.map { handler in
                    { query, courseOnly in
                        courseDetail = nil
                        handler(query, courseOnly)
                    }
                },
                onManageCustomInTimetable: course.isCustom ? {
                    let targetDay = course.day
                    courseDetail = nil
                    openTimetable(targetDay)
                } : nil
            )
        }
        .onChange(of: timetable.session) { _, session in
            if session.isChanging || session == .cleanupRequired { courseDetail = nil }
        }
    }

    private func moduleColumn<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func moduleSection(_ module: HomeModuleID, day: String, visibleCount: Int) -> some View {
        let visible = homePreferences.visibleModules
        let moduleIndex = visible.firstIndex(of: module)
        let targetIndex = dropTargetModule.flatMap { visible.firstIndex(of: $0) }
        let isDropTarget = dropTargetModule == module && draggingModule != module
        let rippleOffset: CGFloat = {
            guard !reduceMotion, let targetIndex, let moduleIndex, dropTargetModule != draggingModule else { return 0 }
            if moduleIndex < targetIndex { return -4 }
            if moduleIndex > targetIndex { return 4 }
            return 0
        }()

        let content = VStack(alignment: .leading, spacing: 8) {
            if isDropTarget {
                Capsule()
                    .fill(appearance.resolvedAccentColor.opacity(0.65))
                    .frame(height: 2.5)
                    .padding(.horizontal, PocketStyle.Space.sm)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .center)))
            }
            if isReorderingModules && homePreferences.moduleReorderEnabled && visibleCount > 1 {
                moduleReorderControls(for: module)
            }
            switch module {
            case .today:
                today(day: selectedDay ?? day, realToday: day)
            case .campusOverview:
                campusOverview(day: day)
            case .favorites:
                favorites
            case .teachingWeek:
                teachingWeek(day: day)
            }
        }
        .opacity((draggingModule == module && dropTargetModule != nil) ? 0.65 : 1.0)
        .offset(y: rippleOffset)
        .animation(PocketMotion.animation(PocketMotion.snappy, reduceMotion: reduceMotion), value: dropTargetModule)

        if homePreferences.moduleReorderEnabled && visibleCount > 1 {
            content
                .draggable(module.rawValue) {
                    Text(module.label)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .modifier(PocketSurface(shape: Capsule(), role: .control, fallback: .card, usesGlass: true))
                        .onAppear { draggingModule = module }
                }
                .dropDestination(for: String.self) { items, _ in
                    defer {
                        draggingModule = nil
                        dropTargetModule = nil
                    }
                    guard let raw = items.first,
                          let source = HomeModuleID(rawValue: raw),
                          source != module else { return false }
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        homePreferences.reorderModule(dragged: source, before: module)
                    }
                    PocketHaptics.selection()
                    return true
                } isTargeted: { targeted in
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        if targeted {
                            dropTargetModule = module
                        } else if dropTargetModule == module {
                            dropTargetModule = nil
                        }
                    }
                }
        } else {
            content
        }
    }

    private func moduleReorderControls(for module: HomeModuleID) -> some View {
        let visible = homePreferences.visibleModules
        let idx = visible.firstIndex(of: module)
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
            Text(module.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                    homePreferences.moveVisibleModule(module, offset: -1)
                }
                PocketHaptics.selection()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.semibold))
                    .frame(width: 28, height: 28)
            }
            .pocketSecondaryButton()
            .disabled(idx == nil || idx == 0)
            .accessibilityLabel("上移\(module.label)")

            Button {
                PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                    homePreferences.moveVisibleModule(module, offset: 1)
                }
                PocketHaptics.selection()
            } label: {
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 28, height: 28)
            }
            .pocketSecondaryButton()
            .disabled(idx == nil || idx == visible.count - 1)
            .accessibilityLabel("下移\(module.label)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.resolvedAccentColor.opacity(0.10), in: Capsule())
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func hero(period: HomeDayPeriod, today: String, topInset: CGFloat) -> some View {
        let campus = preferences.preferredCampus
        let showIllustration = homePreferences.heroBannerEnabled && !appearance.hasCustomBackground
        let night = period == .night
        let textColor: Color = if showIllustration {
            night ? .white : Color(red: 0.08, green: 0.20, blue: 0.34)
        } else {
            .primary
        }
        let secondaryColor: Color = if showIllustration {
            night ? Color.white.opacity(0.84) : Color(red: 0.11, green: 0.29, blue: 0.43)
        } else {
            .secondary
        }
        let motto = homePreferences.resolvedMotto(forDay: today, period: period, seed: poemSalt)
        let anniversaryLine = homePreferences.anniversaryLine(forDay: today)

        return VStack(alignment: .leading, spacing: showIllustration ? 14 : 10) {
            Text("UPC POCKET")
                .font(.caption.weight(.semibold))
                .tracking(2.4)
            Text(period.greeting)
                .font(showIllustration ? .system(size: 34, weight: .bold) : .title.weight(.bold))
                .accessibilityAddTraits(.isHeader)

            if let motto {
                Text(motto)
                    .font(.subheadline)
                    .foregroundStyle(secondaryColor)
                    .lineLimit(2)
                    .contentTransition(.opacity)
                    .onTapGesture {
                        guard homePreferences.mottoMode == .randomPoem else { return }
                        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                            poemSalt += 1
                        }
                        PocketHaptics.selection()
                    }
                    .accessibilityLabel("座右铭 \(motto)")
                    .accessibilityHint(homePreferences.mottoMode == .randomPoem ? "轻点切换另一首诗句" : "")
            }

            if let anniversaryLine {
                HomeAnniversaryBadge(line: anniversaryLine, size: homePreferences.anniversary.textSize)
            }
        }
        .foregroundStyle(textColor)
        .padding(.leading, 20)
        .padding(.trailing, homePreferences.moduleReorderEnabled && homePreferences.visibleModules.count > 1 ? 124 : 72)
        .padding(.vertical, showIllustration ? 28 : 20)
        .padding(.top, topInset)
        .frame(maxWidth: .infinity, minHeight: (showIllustration ? 172 : 122) + topInset, alignment: .leading)
        .background {
            let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
            if showIllustration {
                GeometryReader { geometry in
                    Image("banner_upc_\(campus.rawValue)_\(night ? "night" : "day")")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
                }
                .overlay {
                    let shade = night ? Color(red: 0.06, green: 0.12, blue: 0.23) : Color.white
                    LinearGradient(stops: [.init(color: shade.opacity(0.62), location: 0),
                                           .init(color: shade.opacity(0.24), location: 0.52),
                                           .init(color: .clear, location: 0.78)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .overlay(alignment: .top) {
                    if scheme == .dark && !night {
                        LinearGradient(colors: [.black.opacity(0.44), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: topInset + 20)
                    }
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.74),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            } else {
                LinearGradient(
                    colors: [
                        appearance.resolvedAccentColor.opacity(scheme == .dark ? (transparent ? 0.24 : 0.16) : (transparent ? 0.14 : 0.08)),
                        .clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) {
            let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
            let nightGlassForeground: Color? = (showIllustration && night && transparent) ? .white : nil
            heroControls(transparent: transparent, nightGlassForeground: nightGlassForeground)
                .padding(.horizontal, 20)
                .padding(.top, topInset + 8)
        }
    }

    @ViewBuilder
    private func heroControls(transparent: Bool, nightGlassForeground: Color?) -> some View {
        let buttons = HStack(spacing: 10) {
            if homePreferences.moduleReorderEnabled && homePreferences.visibleModules.count > 1 {
                CampusIconButton(
                    icon: isReorderingModules ? "checkmark" : "arrow.up.arrow.down",
                    label: isReorderingModules ? "完成首页排序" : "调整首页模块顺序",
                    tinted: isReorderingModules
                        ? appearance.resolvedSelectionColor.opacity(transparent ? 0.78 : 1.0)
                        : nil,
                    foreground: isReorderingModules ? .white : nightGlassForeground
                ) {
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        isReorderingModules.toggle()
                    }
                }
            }
            CampusIconButton(
                icon: "gearshape",
                label: "设置",
                foreground: nightGlassForeground,
                action: openSettings
            )
        }
        if #available(iOS 26.0, *), transparent {
            GlassEffectContainer(spacing: 10) { buttons }
        } else {
            buttons
        }
    }

    private func teachingWeek(day: String) -> some View {
        let index = useImported ? imported.index : timetable.index.value
        let cachedWeek = useImported
            ? imported.week(on: day)?.selection
            : (timetable.todayDay == day ? timetable.today.value?.selection : nil)
        let official = AcademicCalendarData.bundled
        let date = CampusClock.date(day)
        let officialTerm = date.flatMap { official?.term(on: $0) }
        return Button {
            PocketHaptics.impactLight()
            openAcademicCalendar()
        } label: {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        PocketIconBadge(icon: "calendar", tint: appearance.resolvedAccentColor, size: 36)
                        Text("教学周").font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.forward").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    if let official, let officialTerm, let date {
                        if officialTerm.isTeaching, let week = officialTerm.week(on: date) {
                            weekProgress(week, total: officialTerm.weeks)
                        } else {
                            Text(officialTerm.title).font(.title3.weight(.semibold))
                        }
                        Text("\(official.academicYear) 学年 · \(officialTerm.isTeaching ? officialTerm.title : "教务处校历")")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if let index,
                              let active = cachedWeek ?? index.activeWeek(on: day), let term = index.term(active.term) {
                        weekProgress(active.number, total: term.totalWeeks)
                        Text("\(term.label) · \(useImported ? "手动导入" : "已同步课表")")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(teachingWeekStatus)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.985))
        .accessibilityIdentifier("home.teachingWeek")
    }

    private func weekProgress(_ week: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("第 \(week) 周 / 共 \(total) 周")
                .font(.title2.weight(.bold).monospacedDigit())
            PocketProgressBar(value: Double(week), total: Double(total), showsEndDot: true)
                .accessibilityLabel("教学周进度")
                .accessibilityValue("第 \(week) 周，共 \(total) 周")
        }
    }

    private var teachingWeekStatus: String {
        if useImported { return "今天不在已导入的学期范围内" }
        if timetable.index.value != nil { return "今天不在已同步的学期范围内" }
        switch timetable.index {
        case .idle, .loading: return "正在读取本机学期信息"
        case .failed(.cacheMissing): return "同步课表后显示教学周进度"
        case .failed(let issue): return issue.title
        case .ready: return "当前教学周待确认"
        }
    }

    private func today(day: String, realToday: String) -> some View {
        let week = useImported ? imported.week(on: day) : (!timetable.session.isChanging && timetable.session != .cleanupRequired && timetable.homeDay == day ? timetable.home.value : nil)
        let todayWeek = !timetable.session.isChanging && timetable.session != .cleanupRequired ? timetable.today.value : nil
        let mergedTerms = BuiltInTimetableTerms.mergeTerms(
            official: (useImported ? imported.index?.terms : timetable.index.value?.terms) ?? []
        )
        let key = HomeAgendaCache.Key(
            day: day, today: realToday, week: week?.presentationID, todayWeek: todayWeek?.presentationID,
            importedRevision: useImported ? imported.revision : nil,
            itemsRevision: planner.itemsRevision,
            customRevision: customCourses.revision &+ (homeworkStore.revision &* 31)
        )
        let customOnDay = projectCustomCoursesForDate(customCourses.courses, day: day, terms: mergedTerms)
        let agenda: HomeAgendaPresentation
        if let cached = agendaCache.entry, cached.key == key {
            agenda = cached.presentation
        } else {
            let baseCourses = week?.courses(on: day) ?? []
            let courses = (baseCourses + customOnDay).sorted {
                ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id)
            }
            let days = HomeDateWindow.days(containing: realToday)
            let marked = Set(days.filter { date in
                let dateWeek = useImported ? imported.week(on: date) : (week?.days.contains(date) == true ? week : todayWeek)
                let dateCustom = projectCustomCoursesForDate(customCourses.courses, day: date, terms: mergedTerms)
                return !planner.items(on: date).isEmpty || !(dateWeek?.courses(on: date).isEmpty ?? true) || !dateCustom.isEmpty || !homeworkStore.itemsDue(on: date).isEmpty
            })
            let timedCourses = courses.compactMap { course -> (String, Int)? in
                guard let time = timetable.time(for: course), let start = time.startMinute else { return nil }
                return (course.id, start)
            }
            let computed = HomeAgendaPresentation(
                rows: HomeAgendaRow.sorted(courses: courses, items: planner.items(on: day),
                                           homework: homeworkStore.itemsDue(on: day),
                                           day: day, time: timetable.time(for:)),
                days: days, marked: marked, timedCourses: timedCourses
            )
            agendaCache.entry = (key, computed)
            agenda = computed
        }
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    Text(CampusClock.longDate(day))
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Button("回今天") {
                        PocketHaptics.selection()
                        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                            selectedDay = realToday
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.resolvedAccentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(appearance.resolvedAccentColor.opacity(0.12), in: Capsule())
                    .opacity(day != realToday ? 1 : 0)
                    .disabled(day == realToday)
                    .accessibilityHidden(day == realToday)
                    Spacer(minLength: 4)
                    Button {
                        PocketHaptics.impactLight()
                        plannerEditorHost.state = PlannerEditorState(day: day)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel("新增本机日程")
                    Button {
                        PocketHaptics.impactLight()
                        openTimetable(day)
                    } label: {
                        Image(systemName: "calendar")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
                    .accessibilityLabel("打开课表")
                }
                .padding(.trailing, -8)
                CampusWeekStrip(days: agenda.days, selection: day, marked: agenda.marked, today: realToday) { selectedDay = $0 }
                HStack(spacing: 6) {
                    if let week {
                        Text("\(week.isImported ? "手动导入" : "课表缓存") · \(CampusClock.shortDate(CampusClock.day(week.fetchedAt))) \(CampusClock.clockLabel(week.fetchedAt))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !customOnDay.isEmpty {
                        Text("仅显示本机自建课程")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(useImported ? "手动导入" : "课表缓存")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !useImported {
                        Button {
                            courseDetail = nil
                            PocketHaptics.impactLight()
                            Task {
                                guard !useImported, (selectedDay ?? realToday) == day else { return }
                                await timetable.refreshHome(on: day)
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("刷新课表缓存")
                        .disabled(timetable.session.isChanging || timetable.session == .cleanupRequired || timetable.index.isLoading)
                    }
                    Spacer(minLength: 0)
                }
                if useImported && !imported.hasRestored {
                    PocketDelayedLoader(isLoading: true) { PocketAgendaSkeleton() }
                } else if useImported && !imported.hasImportedTimetable && customOnDay.isEmpty {
                    StatePanel(title: imported.loadIssue == nil ? "未找到导入课表" : "导入课表读取失败", detail: imported.loadIssue ?? "请前往课表重新导入或切换来源。", icon: "calendar", style: .embedded, actionLabel: "去课表") { openTimetable(day) }
                } else if useImported && week == nil && customOnDay.isEmpty {
                    StatePanel(title: imported.loadIssue == nil ? "这一天不在已导入的学期内" : "导入课表读取失败", detail: imported.loadIssue ?? "手动导入", icon: "calendar", style: .embedded, actionLabel: "查看课表") { openTimetable(day) }
                } else if !useImported && week == nil && customOnDay.isEmpty {
                    homeStatus(day: day)
                }
                if !planner.hasRestored {
                    PocketDelayedLoader(isLoading: true) { PocketInlineBusy(title: "正在读取本机日程") }
                } else if let issue = planner.storageIssue {
                    StatePanel(title: "本机日程", detail: issue, icon: "exclamationmark.circle", style: .embedded)
                }
                if agenda.rows.isEmpty && planner.canEdit {
                    Text(week == nil ? "暂无本机个人日程。" : "当天没有安排。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else if !agenda.rows.isEmpty {
                    HomeAgendaRowsView(
                        agenda: agenda,
                        day: day,
                        realToday: realToday,
                        clock: clock,
                        timetable: timetable,
                        courseDetail: $courseDetail,
                        openPlannerEditor: { plannerEditorHost.state = $0 },
                        openHomeworkEditor: { homeworkEditor = LearningAssignmentEditorState(editing: $0, defaultDay: day) }
                    )
                }
            }
        }
    }

    @ViewBuilder private func homeStatus(day: String) -> some View {
        if timetable.session == .cleanupRequired {
            StatePanel(title: "课表缓存清理失败", detail: "请打开设置重试清除校园课表缓存。本机日程仍可查看。", icon: "exclamationmark.circle", style: .embedded, actionLabel: "打开设置") { openSettings() }
        } else if timetable.session.isChanging {
            PocketDelayedLoader(isLoading: true) { PocketAgendaSkeleton() }
        } else if case .failed(let issue) = timetable.home, timetable.homeDay == day {
            let outside = issue == .cacheMissing && timetable.index.value != nil && timetable.index.value?.activeWeek(on: day) == nil
            StatePanel(title: outside ? "这一天不在已缓存学期内" : (issue == .cacheMissing ? "这一天的课表尚未同步" : "本机课表读取失败"), detail: issue == .cacheMissing ? "课程缓存不可用，本机日程仍可查看。" : issue.detail, icon: "calendar", style: .embedded, actionLabel: "去课表") { openTimetable(day) }
        } else {
            PocketDelayedLoader(isLoading: true) { PocketAgendaSkeleton() }
        }
    }

    private var favorites: some View {
        let shape = PocketStyle.continuous(20)
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                PocketSectionLabel("常用服务")
                Spacer(minLength: 6)
                Button("全部服务") { navigate(.services) }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.resolvedAccentColor)
            }
            if services.pinned.isEmpty {
                StatePanel(title: "还没有置顶服务", detail: "在校园服务中点图钉，将常用服务放到首页。",
                           icon: "pin", actionLabel: "添加常用服务") { navigate(.services) }
            } else {
                PocketUniformGrid(mode: .adaptive(minimum: textSize.isAccessibilitySize ? 210 : 152), spacing: 10) {
                    ForEach(services.pinned) { service in
                        Button {
                            PocketHaptics.impactLight()
                            openService(service)
                        } label: {
                            HStack(spacing: 10) {
                                PocketIconBadge(icon: service.icon, tint: appearance.resolvedAccentColor, size: 36)
                                Text(service.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity, alignment: .leading)
                            .modifier(PocketSurface(shape: shape, role: .card, fallback: .card, usesGlass: transparent))
                        }
                        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.97))
                    }
                }
            }
        }
    }

    private func campusOverview(day: String) -> some View {
        let card = services.services.first { $0.id == "campuscard" }
        let powerID = preferences.preferredCampus == .tangdaowan ? "power" : "gzkpower"
        let powerService = services.services.first { $0.id == powerID }
        let todos = planner.todoItems(completed: false).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("校园账户")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    PocketHaptics.impactLight()
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        overviewMasked.toggle()
                    }
                } label: {
                    Image(systemName: overviewMasked ? "eye.slash" : "eye")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
                .accessibilityLabel(overviewMasked ? "显示账户数值" : "隐藏账户数值")
            }
            PocketUniformGrid(mode: .fixed(textSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                if let card {
                    let snap = schoolAccount.hasSavedAccount && !schoolAccount.isChanging ? cardBalance.snapshot : nil
                    let masked = overviewMasked && snap != nil
                    accountTile("校园卡余额",
                                value: masked ? "••••" : (snap.map { "¥ \($0.totalBalanceText)" } ?? "--"),
                                detail: masked ? "已隐藏" : (schoolAccount.cleanupRequired ? "账号数据待清理" : cardBalance.homeCacheDetail),
                                icon: "creditcard", chevronColor: .green) { openService(card) }
                }
                if let powerService {
                    let reading = power.entry(for: preferences.preferredCampus)
                    let masked = overviewMasked && reading != nil
                    let powerDetail: String = {
                        if masked { return "已隐藏" }
                        if powerID == "power" { return power.homeCacheDetail }
                        if let reading { return "古镇口西区 · \(reading.room)" }
                        return EditionViews.online ? "古镇口西区 · 暂无本机记录" : "古镇口西区 · 在线查询已闭源"
                    }()
                    accountTile("宿舍剩余电量", value: masked ? "••••" : reading.map { "\($0.kwh) 度" } ?? "--",
                                detail: powerDetail,
                                icon: "bolt.fill", chevronColor: .orange) { openService(powerService) }
                }
                let todoDetail = overviewMasked ? "已隐藏" : (todos == 0 ? "全部已完成" : "查看全部待办")
                accountTile("待办事项", value: planner.canEdit ? (overviewMasked ? "••••" : "\(todos) 项") : "--",
                            detail: !planner.hasRestored ? "正在读取" : (planner.storageIssue ?? todoDetail),
                            icon: "checklist", chevronColor: appearance.resolvedAccentColor) {
                    agendaDay = HomeAgendaDay(day: day, initialTodos: true)
                }
            }
        }
    }

    private func accountTile(_ title: String, value: String, detail: String, icon: String, chevronColor: Color, action: @escaping () -> Void) -> some View {
        Button {
            PocketHaptics.impactLight()
            action()
        } label: {
            PocketCard(fillHeight: true, contentAlignment: .topLeading) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        PocketIconBadge(icon: icon, tint: appearance.resolvedAccentColor, size: 34)
                        Text(title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    Text(value)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(chevronColor)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 108, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.97))
    }

    private func sectionHeading(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Button(action, action: perform).font(.subheadline.weight(.medium))
        }
    }
}

@MainActor @Observable
private final class HomePlannerEditorHost {
    var state: PlannerEditorState?
}

private struct HomePlannerEditorPresenter: ViewModifier {
    let planner: LocalPlanner
    @Bindable var host: HomePlannerEditorHost

    func body(content: Content) -> some View {
        content.sheet(item: $host.state) { state in
            PlannerEditor(model: planner, state: state)
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        }
    }
}

struct PlannerAgendaSheet: View {
    let planner: LocalPlanner
    let day: String
    var initialTodos = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 640) {
                PocketCard { PlannerAgenda(model: planner, day: day, initialTodos: initialTodos) }
            }
            .navigationTitle("\(CampusClock.shortDate(day)) 日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .safeAreaInset(edge: .top) {
            ReminderReopenFeedback(model: planner).padding(.horizontal)
        }
        .pocketToastOverlay()
    }
}

// The home window follows the Shanghai calendar, independently of teaching weeks.
enum HomeDateWindow {
    static func days(containing day: String) -> [String] {
        guard let date = CampusClock.date(day) else { return [] }
        let weekday = CampusClock.calendar.component(.weekday, from: date)
        let offset = (weekday + 5) % 7
        guard let monday = CampusClock.calendar.date(byAdding: .day, value: -offset, to: date) else { return [] }
        return (0..<7).compactMap { CampusClock.calendar.date(byAdding: .day, value: $0, to: monday).map(CampusClock.day) }
    }
}

enum HomeAgendaRow: Identifiable {
    case course(CourseMeeting, Int)
    case item(PlannerItem, Int)
    case homework(LearningAssignment, Int)
    var id: String {
        switch self {
        case .course(let course, _): return "course-\(course.id)"
        case .item(let item, _): return "item-\(item.id)"
        case .homework(let hw, _): return "homework-\(hw.id)"
        }
    }
    var minute: Int {
        switch self { case .course(_, let value), .item(_, let value), .homework(_, let value): return value }
    }
    static func sorted(courses: [CourseMeeting], items: [PlannerItem], homework: [LearningAssignment] = [], day: String, time: (CourseMeeting) -> BellTime?) -> [Self] {
        let dayStart = CampusClock.date(day)
        let rows = courses.map { Self.course($0, time($0)?.startMinute ?? Int.max) }
            + items.map { item in
                let minute = item.scheduledAt.map { CampusClock.minuteOfDay(max($0, dayStart ?? $0)) }
                return Self.item(item, minute ?? Int.max)
            }
            + homework.map { hw in
                let minute = hw.dueAt.map(CampusClock.minuteOfDay) ?? Int.max
                return Self.homework(hw, minute)
            }
        return rows.sorted { ($0.minute, $0.id) < ($1.minute, $1.id) }
    }
}

struct HomeAgendaDay: Identifiable {
    let day: String
    var initialTodos = false
    var id: String { "\(day)-\(initialTodos)" }
}

private struct HomeAgendaPresentation {
    let rows: [HomeAgendaRow]
    let days: [String]
    let marked: Set<String>
    let timedCourses: [(id: String, start: Int)]
}

private struct HomeAgendaRowsView: View {
    @Environment(\.appearance) private var appearance
    let agenda: HomeAgendaPresentation
    let day: String
    let realToday: String
    let clock: CampusDisplayClock
    let timetable: TimetableModel
    @Binding var courseDetail: CourseMeeting?
    let openPlannerEditor: (PlannerEditorState) -> Void
    let openHomeworkEditor: (LearningAssignment) -> Void

    var body: some View {
        let minute: Int? = if day == realToday && !agenda.timedCourses.isEmpty {
            clock.minute
        } else {
            nil
        }
        let nextCourseID = minute.flatMap { minute in agenda.timedCourses.first { $0.start >= minute }?.id }
        VStack(alignment: .leading, spacing: 12) {
            ForEach(agenda.rows) { row in
                switch row {
                case .course(let course, _):
                    let time = timetable.time(for: course)
                    Button {
                        PocketHaptics.impactLight()
                        courseDetail = course
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            if let minute, let start = time?.startMinute, let end = time?.endMinute,
                               start <= minute && minute < end {
                                courseStatus("上课中", color: .green)
                            } else if course.id == nextCourseID {
                                courseStatus("下一节课", color: appearance.resolvedAccentColor)
                            }
                            Text("课程").font(.caption).foregroundStyle(.secondary)
                            CourseRow(course: course, time: time)
                        }.contentShape(Rectangle())
                    }.buttonStyle(PocketPressButtonStyle(pressedScale: 0.99))
                case .item(let item, _):
                    Button {
                        PocketHaptics.impactLight()
                        openPlannerEditor(PlannerEditorState(item: item, day: day))
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("个人日程").font(.caption).foregroundStyle(.secondary)
                                Text(item.title).strikethrough(item.isCompleted)
                                if let time = item.scheduleLabel(on: day) {
                                    Text(time).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(PocketPressButtonStyle(pressedScale: 0.99))
                case .homework(let hw, _):
                    Button {
                        PocketHaptics.impactLight()
                        openHomeworkEditor(hw)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("作业").font(.caption).foregroundStyle(appearance.resolvedAccentColor)
                                Text(hw.title).strikethrough(hw.completed)
                                Text("\(hw.metaLabel)\(hw.deadlineLabel().map { " · \($0)" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(!hw.completed && (hw.dueAt.map { $0 <= .now } == true) ? Color.red : Color.secondary)
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(PocketPressButtonStyle(pressedScale: 0.99))
                    .accessibilityIdentifier("home_timetable_homework_\(hw.id)")
                }
            }
        }
    }

    private func courseStatus(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
    }
}
