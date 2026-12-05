import SwiftUI

struct HomeView: View {
    @Environment(\.appearance) private var appearance
    let timetable: TimetableModel
    let imported: ImportedTimetableStore
    @AppStorage("timetable.showImported") private var showImported = false
    private var useImported: Bool { showImported }
    let classrooms: ClassroomModel
    let planner: LocalPlanner
    let services: ServiceDirectory
    let power: PowerModel
    let navigate: (CampusDestination) -> Void
    let openSettings: () -> Void
    let openService: (CampusService) -> Void
    let openClassrooms: () -> Void
    let openDirectory: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var courseDetail: CourseMeeting?
    @State private var agendaDay: HomeAgendaDay?
    @State private var plannerEditor: PlannerEditorState?
    @State private var selectedDay: String?
    @State private var previousToday: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let day = CampusClock.day(context.date)
            GeometryReader { geometry in
                PageScroll {
                    VStack(alignment: .leading, spacing: 16) {
                        hero(at: context.date, day: day)
                        if geometry.size.width >= 720 && !textSize.isAccessibilitySize {
                            HStack(alignment: .top, spacing: 16) {
                                VStack(spacing: 16) {
                                    today(day: selectedDay ?? day, realToday: day, now: context.date)
                                    agenda(day: day)
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: 16) {
                                    teachingWeek(day: day)
                                    favorites
                                    campusOverview
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            teachingWeek(day: day)
                            today(day: selectedDay ?? day, realToday: day, now: context.date)
                            agenda(day: day)
                            favorites
                            campusOverview
                        }
                    }
                }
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
                PlannerAgendaSheet(planner: planner, day: selection.day)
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

    private func hero(at now: Date, day: String) -> some View {
        let hour = CampusClock.minuteOfDay(now) / 60
        let campus = classrooms.preferredCampus
        let night = !(5...17).contains(hour)
        let textColor = night ? Color.white : Color(red: 0.08, green: 0.20, blue: 0.34)
        let shape = RoundedRectangle(cornerRadius: 26)

        return VStack(alignment: .leading, spacing: 9) {
            Text(CampusClock.weekday(day) + "  " + CampusClock.shortDate(day))
                .font(.subheadline.weight(.semibold).monospacedDigit())
            Text(greeting(at: hour))
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Label("\(campus.name)校区", systemImage: "mappin")
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(textColor)
        .padding(.leading, 20)
        .padding(.trailing, 66)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Image("banner_upc_\(campus.rawValue)_\(night ? "night" : "day")")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
            }
            .overlay {
                let shade = night ? Color(red: 0.06, green: 0.12, blue: 0.23) : Color.white
                LinearGradient(stops: [.init(color: shade.opacity(0.87), location: 0),
                                       .init(color: shade.opacity(0.65), location: 0.46),
                                       .init(color: shade.opacity(0.02), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(shape)
        .overlay(alignment: .topTrailing) {
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(textColor)
                    .frame(width: 44, height: 44)
                    .background(night ? Color.black.opacity(0.48) : Color.white.opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            .padding(12)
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
        return PocketCard {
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

    private func today(day: String, realToday: String, now: Date) -> some View {
        let week = useImported ? imported.week(on: day) : (!timetable.session.isChanging && timetable.session != .cleanupRequired && timetable.homeDay == day ? timetable.home.value : nil)
        let courses = week?.courses(on: day) ?? []
        let items = planner.items(on: day)
        let rows = HomeAgendaRow.sorted(courses: courses, items: items, time: timetable.time(for:))
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeading("当天安排", action: "打开课表") { navigate(.timetable) }
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(HomeDateWindow.days(containing: realToday), id: \.self) { date in
                        Button { selectedDay = date } label: {
                            TimetableDayLabel(day: date, selected: date == day)
                                .padding(.horizontal, 4).frame(minWidth: 43, minHeight: 49)
                                .background(date == day ? appearance.accent.color.opacity(0.17) : PocketStyle.card,
                                            in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
            HStack {
                if day != realToday { Button("回今天") { selectedDay = realToday } }
                Spacer()
                Button("管理日程") { agendaDay = HomeAgendaDay(day: day) }
            }.font(.subheadline)
            if !useImported {
                Button {
                    courseDetail = nil
                    Task {
                        guard !useImported, (selectedDay ?? realToday) == day else { return }
                        await timetable.refreshHome(on: day)
                    }
                } label: {
                    Label("刷新课表缓存", systemImage: "arrow.clockwise")
                }
                .font(.subheadline)
                .disabled(timetable.session.isChanging || timetable.session == .cleanupRequired || timetable.index.isLoading)
            }
            if useImported && !imported.hasRestored {
                BusyPanel(title: "正在读取导入课表")
            } else if useImported && !imported.hasImportedTimetable {
                StatePanel(title: imported.loadIssue == nil ? "未找到导入课表" : "导入课表读取失败", detail: imported.loadIssue ?? "请前往课表重新导入或切换来源。", icon: "calendar", actionLabel: "去课表") { navigate(.timetable) }
            } else if useImported && week == nil {
                StatePanel(title: imported.loadIssue == nil ? "这一天不在已导入的学期内" : "导入课表读取失败", detail: imported.loadIssue ?? "手动导入", icon: "calendar", actionLabel: "查看课表") { navigate(.timetable) }
            } else if !useImported && week == nil {
                homeStatus(day: day)
            }
            if let issue = planner.storageIssue {
                StatePanel(title: "本机日程读取失败", detail: issue, icon: "exclamationmark.circle")
            }
            if let week {
                Label("\(week.isImported ? "手动导入" : "本机缓存") · \(CampusClock.shortDate(CampusClock.day(week.fetchedAt))) \(CampusClock.clockLabel(week.fetchedAt))", systemImage: "internaldrive")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if rows.isEmpty && planner.storageIssue == nil {
                Text(week == nil ? "没有本机个人日程。" : "当天没有安排。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if !rows.isEmpty {
                PocketCard {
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
            StatePanel(title: outside ? "这一天不在已缓存学期内" : (issue == .cacheMissing ? "这一天的课表尚未同步" : "本机课表读取失败"), detail: issue == .cacheMissing ? "课程缓存不可用，本机日程仍可查看。" : issue.detail, icon: "calendar", actionLabel: "去课表") { navigate(.timetable) }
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

    private func agenda(day: String) -> some View {
        let items = (planner.items(on: day) + planner.overdueItems(before: day) + planner.unscheduledItems)
            .filter { !$0.isCompleted }
        let minutes = planner.focusedMinutes(on: day)
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeading("个人日程", action: "管理") { agendaDay = HomeAgendaDay(day: day) }
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    if items.isEmpty {
                        Text("暂无待处理的日程或待办")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items.prefix(2)) { item in
                        HStack(spacing: 10) {
                            PocketIconBadge(icon: "checkmark.circle", tint: .indigo, size: 30)
                            Text(item.title).font(.subheadline.weight(.medium))
                            Spacer(minLength: 6)
                            Text(plannerTime(item, today: day))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        navigate(.focus)
                    } label: {
                        Label("今日专注 \(minutes) 分钟", systemImage: "timer")
                            .font(.subheadline)
                    }
                }
            }
        }
    }

    private func plannerTime(_ item: PlannerItem, today: String) -> String {
        guard let scheduled = item.scheduledAt else { return "待办" }
        let day = CampusClock.day(scheduled)
        return day == today ? CampusClock.clockLabel(scheduled) : "逾期 \(CampusClock.shortDate(day))"
    }

    private var favorites: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("常用服务", action: "服务广场") { navigate(.services) }
            if services.pinned.isEmpty {
                StatePanel(title: "还没有置顶服务", detail: "在服务广场点星标，将常用服务放到首页。",
                           icon: "star", actionLabel: "添加常用服务") { navigate(.services) }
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

    private var campusOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("校园概览")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            PocketCard {
                VStack(spacing: 10) {
                    Button(action: openClassrooms) {
                        metric("空闲教室", detail: classroomSummary, icon: "door.left.hand.open",
                               color: .indigo)
                    }
                    .buttonStyle(.plain)
                    Divider()
                    Button(action: openDirectory) {
                        metric("校园通讯录", detail: "公开办公电话与办事地点 · 可离线查看",
                               icon: "person.crop.rectangle", color: .orange)
                    }
                    .buttonStyle(.plain)
                    if let card = services.services.first(where: { $0.id == "campuscard" }) {
                        Divider()
                        Button {
                            openService(card)
                        } label: {
                            metric("校园卡", detail: "余额查询待接入 · 打开校方网页", icon: card.icon, color: card.tint)
                        }
                        .buttonStyle(.plain)
                    }
                    let powerID = classrooms.preferredCampus == .tangdaowan ? "power" : "gzkpower"
                    if let powerService = services.services.first(where: { $0.id == powerID }) {
                        Divider()
                        Button {
                            openService(powerService)
                        } label: {
                            let detail = powerID == "power" ? power.summary : powerService.subtitle
                            metric(powerService.title, detail: detail, icon: powerService.icon, color: powerService.tint)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var classroomSummary: String {
        switch classrooms.availability {
        case .idle: "查询后显示符合条件的教室数"
        case .loading: "正在查询 \(classrooms.filters.campus.name)"
        case .failed: "上次查询失败 · 打开后可重试"
        case .ready(let result):
            "\(classrooms.filters.campus.name) · \(CampusClock.shortDate(classrooms.filters.day)) · \(result.rooms.count) 间"
        }
    }

    private func metric(_ title: String, detail: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.primary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 640) {
                PocketCard { PlannerAgenda(model: planner, day: day) }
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
    var id: String { day }
}
