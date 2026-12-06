import SwiftUI

struct HomeView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    let timetable: TimetableModel
    let imported: ImportedTimetableStore
    @AppStorage("timetable.showImported") private var showImported = false
    private var useImported: Bool { showImported }
    let classrooms: ClassroomModel
    let planner: LocalPlanner
    let services: ServiceDirectory
    let power: PowerModel
    let cardBalance: CardBalanceModel
    let navigate: (CampusDestination) -> Void
    let openTimetable: (String) -> Void
    let openSettings: () -> Void
    let openService: (CampusService) -> Void
    let openOfficial: (URL) -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var courseDetail: CourseMeeting?
    @State private var agendaDay: HomeAgendaDay?
    @State private var plannerEditor: PlannerEditorState?
    @SceneStorage("home.selectedDay") private var selectedDay: String?
    @State private var previousToday: String?
    @AppStorage("home.overviewMasked") private var overviewMasked = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let day = CampusClock.day(context.date)
            GeometryReader { geometry in
                let topInset = geometry.safeAreaInsets.top
                PageScroll(maxWidth: .infinity, horizontalPadding: 0, verticalPadding: 0) {
                    VStack(alignment: .leading, spacing: 16) {
                        hero(at: context.date, topInset: topInset)
                        VStack(alignment: .leading, spacing: 16) {
                            today(day: selectedDay ?? day, realToday: day, now: context.date)
                            campusOverview(day: day)
                            favorites
                            teachingWeek(day: day)
                        }
                        .frame(maxWidth: 720)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
            }
            .task(id: day) { await timetable.loadToday(on: day) }
            .onChange(of: day, initial: true) { _, newDay in
                let days = HomeDateWindow.days(containing: newDay)
                if selectedDay == nil || selectedDay == previousToday || !days.contains(selectedDay ?? "") {
                    selectedDay = newDay
                }
                previousToday = newDay
                courseDetail = nil
            }
            .task(id: "\(selectedDay ?? day)|\(timetable.cacheRevision)|\(timetable.session.description)|\(showImported)") {
                if !useImported { await timetable.loadHome(on: selectedDay ?? day) }
            }
            .onChange(of: selectedDay) { _, _ in courseDetail = nil }
            .onChange(of: showImported) { _, _ in courseDetail = nil }
            .onChange(of: imported.revision) { _, _ in courseDetail = nil }
            .onChange(of: timetable.cacheRevision) { _, _ in courseDetail = nil }
            .sheet(item: $agendaDay) { selection in
                PlannerAgendaSheet(planner: planner, day: selection.day, initialTodos: selection.initialTodos)
            }
            .sheet(item: $plannerEditor) { state in
                PlannerEditor(model: planner, state: state)
                    .environment(\.calendar, CampusClock.calendar)
                    .environment(\.timeZone, CampusClock.timeZone)
            }
        }
        .navigationTitle("首页")
        .sheet(item: $courseDetail) { course in
            CourseDetailView(course: course, time: timetable.time(for: course))
        }
        .onChange(of: timetable.session) { _, session in
            if session.isChanging || session == .cleanupRequired { courseDetail = nil }
        }
    }

    private func hero(at now: Date, topInset: CGFloat) -> some View {
        let hour = CampusClock.minuteOfDay(now) / 60
        let campus = classrooms.preferredCampus
        let night = !(5...17).contains(hour)
        let textColor = night ? Color.white : Color(red: 0.08, green: 0.20, blue: 0.34)
        return VStack(alignment: .leading, spacing: 22) {
            Text("UPC POCKET")
                .font(.subheadline.weight(.bold))
                .tracking(2)
            Text(greeting(at: hour))
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(textColor)
        .padding(.leading, 20)
        .padding(.trailing, 66)
        .padding(.vertical, 32)
        .padding(.top, topInset)
        .frame(maxWidth: .infinity, minHeight: 172 + topInset, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Image("banner_upc_\(campus.rawValue)_\(night ? "night" : "day")")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
            }
            .overlay {
                let shade = night ? Color(red: 0.06, green: 0.12, blue: 0.23) : Color.white
                LinearGradient(stops: [.init(color: shade.opacity(0.60), location: 0),
                                       .init(color: shade.opacity(0.22), location: 0.50),
                                       .init(color: .clear, location: 0.76)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .overlay(alignment: .top) {
                if scheme == .dark && !night {
                    LinearGradient(colors: [.black.opacity(0.44), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: topInset + 20)
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.56),
                                       .init(color: PocketStyle.background, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) {
            CampusIconButton(icon: "gearshape", label: "设置", action: openSettings)
                .padding(.horizontal, 20)
                .padding(.top, topInset + 8)
        }
    }

    private func greeting(at hour: Int) -> String {
        switch hour {
        case 5...10: "早上好"
        case 11...13: "中午好"
        case 14...17: "下午好"
        default: "晚上好"
        }
    }

    private func teachingWeek(day: String) -> some View {
        let index = useImported ? imported.index : timetable.index.value
        let cachedWeek = useImported
            ? imported.week(on: day)?.selection
            : (timetable.todayDay == day ? timetable.today.value?.selection : nil)
        return Button { openTimetable(day) } label: {
            PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "calendar", tint: appearance.accent.color)
                    Text("教学周").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(useImported ? "手动导入" : timetable.session.description)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if let index,
                   let active = cachedWeek ?? index.activeWeek(on: day), let term = index.term(active.term) {
                    Text("第 \(active.number) 周 / 共 \(term.totalWeeks) 周")
                        .font(.title3.weight(.semibold).monospacedDigit())
                    ProgressView(value: Double(active.number), total: Double(term.totalWeeks))
                        .accessibilityLabel("教学周进度")
                        .accessibilityValue("第 \(active.number) 周，共 \(term.totalWeeks) 周")
                    Text(term.label).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(teachingWeekStatus)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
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

    private func today(day: String, realToday: String, now: Date) -> some View {
        let week = useImported ? imported.week(on: day) : (!timetable.session.isChanging && timetable.session != .cleanupRequired && timetable.homeDay == day ? timetable.home.value : nil)
        let courses = week?.courses(on: day) ?? []
        let items = planner.items(on: day)
        let rows = HomeAgendaRow.sorted(courses: courses, items: items, time: timetable.time(for:))
        let days = HomeDateWindow.days(containing: realToday)
        let marked = Set(days.filter { date in
            let todayWeek = !timetable.session.isChanging && timetable.session != .cleanupRequired ? timetable.today.value : nil
            let dateWeek = useImported ? imported.week(on: date) : (week?.days.contains(date) == true ? week : todayWeek)
            return !planner.items(on: date).isEmpty || !(dateWeek?.courses(on: date).isEmpty ?? true)
        })
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(CampusClock.longDate(day)).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                CampusIconButton(icon: "plus", label: "新增本机日程") {
                    plannerEditor = PlannerEditorState(day: day)
                }
                CampusIconButton(icon: "calendar", label: "打开课表") { openTimetable(day) }
            }
            CampusWeekStrip(days: days, selection: day, marked: marked) { selectedDay = $0 }
            if day != realToday { Button("回今天") { selectedDay = realToday }.font(.subheadline) }
            HStack {
                if let week {
                    Label("\(week.isImported ? "手动导入" : "课表缓存") · \(CampusClock.shortDate(CampusClock.day(week.fetchedAt))) \(CampusClock.clockLabel(week.fetchedAt))", systemImage: "internaldrive")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(useImported ? "手动导入" : "课表缓存").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !useImported {
                    Button {
                        courseDetail = nil
                        Task {
                            guard !useImported, (selectedDay ?? realToday) == day else { return }
                            await timetable.refreshHome(on: day)
                        }
                    } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("刷新课表缓存")
                    .disabled(timetable.session.isChanging || timetable.session == .cleanupRequired || timetable.index.isLoading)
                }
            }
            if useImported && !imported.hasRestored {
                BusyPanel(title: "正在读取导入课表")
            } else if useImported && !imported.hasImportedTimetable {
                StatePanel(title: imported.loadIssue == nil ? "未找到导入课表" : "导入课表读取失败", detail: imported.loadIssue ?? "请前往课表重新导入或切换来源。", icon: "calendar", actionLabel: "去课表") { openTimetable(day) }
            } else if useImported && week == nil {
                StatePanel(title: imported.loadIssue == nil ? "这一天不在已导入的学期内" : "导入课表读取失败", detail: imported.loadIssue ?? "手动导入", icon: "calendar", actionLabel: "查看课表") { openTimetable(day) }
            } else if !useImported && week == nil {
                homeStatus(day: day)
            }
            if let issue = planner.storageIssue {
                StatePanel(title: "本机日程读取失败", detail: issue, icon: "exclamationmark.circle")
            }
            if rows.isEmpty && planner.storageIssue == nil {
                Text(week == nil ? "没有本机个人日程。" : "当天没有安排。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                        ForEach(rows) { row in
                            switch row {
                            case .course(let course, _):
                                Button { courseDetail = course } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        if day == realToday, let time = timetable.time(for: course),
                                           let start = time.startMinute, let end = time.endMinute,
                                           CampusClock.minuteOfDay(now) >= start && CampusClock.minuteOfDay(now) < end {
                                            courseStatus("上课中", color: .green)
                                        } else if day == realToday && course.id == week?.nextCourse(at: now, time: timetable.time(for:))?.id {
                                            courseStatus("下一节课", color: appearance.accent.color)
                                        }
                                        Text("课程").font(.caption).foregroundStyle(.secondary)
                                        CourseRow(course: course, time: timetable.time(for: course))
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            case .item(let item, _):
                                Button { plannerEditor = PlannerEditorState(item: item, day: day) } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text("个人日程").font(.caption).foregroundStyle(.secondary)
                                            Text(item.title).strikethrough(item.isCompleted)
                                        }
                                        Spacer()
                                        if let date = item.scheduledAt { Text(CampusClock.clockLabel(date)).monospacedDigit() }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                }
            }
            }
        }
    }

    @ViewBuilder private func homeStatus(day: String) -> some View {
        if timetable.session == .cleanupRequired {
            StatePanel(title: "课表缓存清理失败", detail: "请打开设置重试清除校园课表缓存。本机日程仍可查看。", icon: "exclamationmark.circle", actionLabel: "打开设置") { openSettings() }
        } else if timetable.session.isChanging {
            BusyPanel(title: "正在切换课表会话")
        } else if case .failed(let issue) = timetable.home, timetable.homeDay == day {
            let outside = issue == .cacheMissing && timetable.index.value != nil && timetable.index.value?.activeWeek(on: day) == nil
            StatePanel(title: outside ? "这一天不在已缓存学期内" : (issue == .cacheMissing ? "这一天的课表尚未同步" : "本机课表读取失败"), detail: issue == .cacheMissing ? "课程缓存不可用，本机日程仍可查看。" : issue.detail, icon: "calendar", actionLabel: "去课表") { openTimetable(day) }
        } else {
            BusyPanel(title: "正在读取课表")
        }
    }

    private func courseStatus(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
    }

    private var favorites: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("常用服务", action: "全部服务") { navigate(.services) }
            if services.pinned.isEmpty {
                StatePanel(title: "还没有置顶服务", detail: "在校园服务中点图钉，将常用服务放到首页。",
                           icon: "pin", actionLabel: "添加常用服务") { navigate(.services) }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 210 : 130), spacing: 9, alignment: .top)],
                          spacing: 9) {
                    ForEach(services.pinned) { service in
                        Button {
                            openService(service)
                        } label: {
                            PocketCard {
                                HStack(spacing: 7) {
                                    PocketIconBadge(icon: service.icon, tint: service.tint, size: 30)
                                    Text(service.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                }
                                .frame(minHeight: 32)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func campusOverview(day: String) -> some View {
        let card = services.services.first { $0.id == "campuscard" }
        let powerID = classrooms.preferredCampus == .tangdaowan ? "power" : "gzkpower"
        let powerService = services.services.first { $0.id == powerID }
        let todos = planner.todoItems(completed: false).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                CampusPageTitle("校园账户")
                Spacer()
                CampusIconButton(icon: overviewMasked ? "eye.slash" : "eye", label: overviewMasked ? "显示账户数值" : "隐藏账户数值") {
                    overviewMasked.toggle()
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                if let card {
                    let snap = cardBalance.snapshot
                    let masked = overviewMasked && snap != nil
                    accountTile("校园卡余额",
                                value: masked ? "••••" : (snap.map { "¥\($0.totalBalanceText)" } ?? "--"),
                                detail: masked ? "已隐藏" : (snap != nil ? "最近同步快照" : (cardBalance.gate == .missing ? "设置账号后查询" : "点按查询余额")),
                                icon: "creditcard", color: card.tint) { openService(card) }
                }
                if let powerService {
                    let reading = powerID == "power" ? power.entry : nil
                    let masked = overviewMasked && reading != nil
                    let powerDetail: String = {
                        if masked { return "已隐藏" }
                        if powerID == "power" {
                            if let issue = power.issue { return issue }
                            guard let reading else { return "尚无本机记录" }
                            return reading.isQueried ? "校方实时查询" : "本机手工记录"
                        }
                        return "古镇口西区查询"
                    }()
                    accountTile("宿舍剩余电量", value: masked ? "••••" : reading.map { "\($0.kwh) 度" } ?? "--",
                                detail: powerDetail,
                                icon: "bolt.fill", color: powerService.tint) { openService(powerService) }
                }
                if let card, case .cardBalance(let portal) = card.route {
                    accountTile("校园卡官网", value: "官方入口", detail: "查看学校流水页", icon: "safari", color: card.tint) { openOfficial(portal) }
                }
                let todoDetail = overviewMasked ? "已隐藏" : (todos == 0 ? "全部已完成" : "查看全部待办")
                accountTile("待办事项", value: planner.storageIssue == nil ? (overviewMasked ? "••••" : "\(todos) 项") : "--",
                            detail: planner.storageIssue == nil ? todoDetail : "本机数据读取失败", icon: "checklist", color: .blue) {
                    agendaDay = HomeAgendaDay(day: day, initialTodos: true)
                }
            }
        }
    }

    private func accountTile(_ title: String, value: String, detail: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        PocketIconBadge(icon: icon, tint: color, size: 30)
                        Text(title).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                    Text(value).font(.title2.weight(.semibold)).monospacedDigit()
                    HStack {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(color)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
        }.buttonStyle(.plain)
    }

    private func sectionHeading(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Button(action, action: perform).font(.subheadline.weight(.medium))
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
    var id: String {
        switch self {
        case .course(let course, _): return "course-\(course.id)"
        case .item(let item, _): return "item-\(item.id)"
        }
    }
    var minute: Int {
        switch self { case .course(_, let value), .item(_, let value): return value }
    }
    static func sorted(courses: [CourseMeeting], items: [PlannerItem], time: (CourseMeeting) -> BellTime?) -> [Self] {
        let rows = courses.map { Self.course($0, time($0)?.startMinute ?? Int.max) }
            + items.map { Self.item($0, $0.scheduledAt.map(CampusClock.minuteOfDay) ?? Int.max) }
        return rows.sorted { ($0.minute, $0.id) < ($1.minute, $1.id) }
    }
}

struct HomeAgendaDay: Identifiable {
    let day: String
    var initialTodos = false
    var id: String { "\(day)-\(initialTodos)" }
}
