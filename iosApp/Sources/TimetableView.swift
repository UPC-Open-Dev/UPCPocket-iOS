import SwiftUI

private enum TimetableLayout: String {
    case automatic, grid, day
}

struct TimetableView: View {
    @Environment(\.appearance) private var appearance
    let model: TimetableModel
    let planner: LocalPlanner
    let imported: ImportedTimetableStore
    @Binding var focusedDay: String?

    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("timetable.layout") private var layout: TimetableLayout = .automatic
    @State private var courseDetail: TimetableGridBlock?
    @State private var showAgenda = false
    @AppStorage("timetable.showImported") private var showImported = false

    @AppStorage("timetable_display_mode") private var displayMode = "all"
    private var useImported: Bool { showImported }
    private var shownIndex: SchoolIndex? { useImported ? imported.index : model.index.value }
    private var shownSelection: WeekSelection? { useImported ? imported.selection : model.selection }
    private var shownWeek: LoadPhase<SchoolWeek> {
        guard useImported else {
            if model.session.isChanging { return .loading }
            return model.week
        }
        return imported.week.map { .ready($0) } ?? .failed(.cacheMissing)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let today = CampusClock.day(context.date)
            GeometryReader { geometry in
                let width = max(0, min(1120, geometry.size.width - 40))
                let selectedDay = shownWeek.value.flatMap { day(in: $0, today: today) }
                PageScroll {
                    VStack(spacing: 14) {
                        controls
                        if !useImported, let issue = model.notice { issuePanel(issue) }
                        if let issue = imported.loadIssue {
                            StatePanel(title: "本机课表读取提示", detail: issue, icon: "exclamationmark.circle")
                        }
                        content(width: width, today: today, selectedDay: selectedDay)
                        if displayMode != "courses" {
                            PocketCard { PlannerAgenda(model: planner, day: selectedDay ?? today) }
                        }
                    }
                }
            }
        }
        .onAppear { if displayMode != "courses" && displayMode != "all" { displayMode = "all" } }
        .onChange(of: displayMode) { _, value in if value == "courses" { showAgenda = false } }
        .navigationTitle("课表")
        .timetableImport(imported) {
            showImported = true
            focusedDay = nil
            courseDetail = nil
        }
        .toolbar {
            if displayMode != "courses" {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAgenda = true
                    } label: {
                        Label("个人日程", systemImage: "checklist")
                    }
                }
            }
        }
        .sheet(isPresented: $showAgenda) {
            let today = CampusClock.day(.now)
            PlannerAgendaSheet(planner: planner, day: shownWeek.value.flatMap { day(in: $0, today: today) } ?? today)
        }
        .sheet(item: $courseDetail) { block in
            if block.courses.count == 1, let course = block.courses.first {
                CourseDetailView(course: course, time: model.time(for: course))
            } else {
                CourseGroupView(courses: block.courses, time: model.time(for:))
            }
        }
        .onChange(of: imported.revision) { _, _ in courseDetail = nil }
        .onChange(of: model.cacheRevision) { _, _ in courseDetail = nil }
        .onChange(of: shownSelection) { _, _ in courseDetail = nil }
        .onChange(of: useImported) { _, _ in
            focusedDay = nil
            courseDetail = nil
        }
        .onChange(of: model.session) { _, session in
            if session.isChanging || session == .cleanupRequired { courseDetail = nil }
        }
    }

    private var controls: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Picker("显示范围", selection: $displayMode) {
                    Text("全部").tag("all")
                    Text("仅看课程").tag("courses")
                }.pickerStyle(.segmented)
                if imported.hasImportedTimetable || showImported {
                    Picker("课表来源", selection: $showImported) {
                        Text("校园课表").tag(false)
                        Text("导入课表").tag(true)
                    }.pickerStyle(.segmented)
                }
                if let info = shownIndex, let selected = shownSelection, let term = info.term(selected.term) {
                    Picker("学期", selection: termSelection(info: info, selected: selected)) {
                        ForEach(info.terms) { Text($0.label).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityLabel("学期")
                    .disabled(!useImported && !model.allowsWeekActions)

                    HStack(spacing: 5) {
                        weekArrow("chevron.left", label: "上一周", number: selected.number - 1, term: term)
                        Picker("教学周", selection: weekSelection(selected)) {
                            ForEach(1...term.totalWeeks, id: \.self) { Text("第 \($0) 周").tag($0) }
                        }
                        .pickerStyle(.menu)
                        .disabled(!useImported && !model.allowsWeekActions)
                        weekArrow("chevron.right", label: "下一周", number: selected.number + 1, term: term)
                    }
                }
                if !useImported {
                    Label(model.session.description,
                          systemImage: model.session == .signedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    syncButton
                }
            }
        }
    }

    private var syncLabel: String { model.session == .signedIn ? "同步所选周" : "登录并同步" }

    private var canSync: Bool {
        model.allowsWeekActions && (model.session != .signedIn || model.selection != nil)
    }

    private var syncButton: some View {
        Button {
            Task { await model.synchronize() }
        } label: {
            if model.isSyncing {
                ProgressView().accessibilityLabel("正在同步所选周")
            } else {
                Label(syncLabel, systemImage: model.session == .signedIn ? "arrow.clockwise" : "person.crop.circle")
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSync)
    }

    private func termSelection(info: SchoolIndex, selected: WeekSelection) -> Binding<TermID> {
        Binding(get: { selected.term }, set: { id in
            guard id != selected.term, let term = info.term(id) else { return }
            let week = term.week(on: CampusClock.day(.now)) ?? 1
            select(WeekSelection(term: id, number: week))
        })
    }

    private func weekSelection(_ selected: WeekSelection) -> Binding<Int> {
        Binding(get: { selected.number }, set: { number in
            guard number != selected.number else { return }
            select(WeekSelection(term: selected.term, number: number))
        })
    }

    private func select(_ selection: WeekSelection) {
        if useImported { imported.select(selection) }
        else { Task { await model.select(selection) } }
    }

    private func weekArrow(_ icon: String, label: String, number: Int, term: SchoolTerm) -> some View {
        Button {
            select(WeekSelection(term: term.id, number: number))
        } label: {
            Image(systemName: icon).frame(minWidth: 34, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .disabled((!useImported && !model.allowsWeekActions) || !(1...term.totalWeeks).contains(number))
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func content(width: CGFloat, today: String, selectedDay: String?) -> some View {
        if useImported && !imported.hasRestored {
            BusyPanel(title: "正在读取导入课表")
        } else if useImported && !imported.hasImportedTimetable {
            StatePanel(title: imported.loadIssue == nil ? "未找到导入课表" : "导入课表读取失败", detail: imported.loadIssue ?? "请重新导入或切换到校园课表。", icon: "tray")
        } else {
            switch shownWeek {
            case .idle, .loading:
                BusyPanel(title: model.isSyncing ? "正在同步所选周" : "正在读取课表")
            case .failed(let issue):
                issuePanel(issue)
            case .ready(let week):
                let choice = layoutChoice(width: width)
                VStack(alignment: .leading, spacing: 12) {
                    cacheCaption(week)
                    Picker("课表视图", selection: choice) {
                        Label("周网格", systemImage: "square.grid.3x3").tag(TimetableLayout.grid)
                        Label("日列表", systemImage: "list.bullet").tag(TimetableLayout.day)
                    }
                    .pickerStyle(.segmented)
                    if !week.hasCourses {
                        dayPicker(week.days, selectedDay: selectedDay)
                        StatePanel(title: "本周无课", detail: "本机已保存本周完整的七天。", icon: "calendar.badge.checkmark")
                    } else if choice.wrappedValue == .grid {
                        TimetableGrid(week: week, availableWidth: width, today: today, selectedDay: selectedDay,
                                      time: model.time(for:), selectDay: { focusedDay = $0 }, showDetails: { courseDetail = $0 })
                    } else {
                        dayPicker(week.days, selectedDay: selectedDay)
                        dayList(week, selectedDay: selectedDay)
                    }
                }
            }
        }

    }

    private func layoutChoice(width: CGFloat) -> Binding<TimetableLayout> {
        Binding(
            get: {
                if layout != .automatic { return layout }
                return WeekLayout.usesColumns(width: width, accessibilitySize: textSize.isAccessibilitySize) ? .grid : .day
            },
            set: { layout = $0 }
        )
    }

    private func day(in week: SchoolWeek, today: String) -> String? {
        if let focusedDay, week.days.contains(focusedDay) { return focusedDay }
        return week.days.contains(today) ? today : week.days.first
    }

    @ViewBuilder
    private func issuePanel(_ issue: PocketIssue) -> some View {
        if model.session == .cleanupRequired {
            StatePanel(title: issue.title, detail: issue.detail, icon: "exclamationmark.circle", actionLabel: "重试清除缓存") {
                Task { await model.signOut() }
            }
        } else if issue == .storage || issue == .superseded {
            StatePanel(title: issue.title, detail: issue.detail, icon: "exclamationmark.circle", actionLabel: "重读本机缓存") {
                Task { await model.reloadCache() }
            }
        } else if issue != .loginInProgress && canSync {
            StatePanel(title: issue.title, detail: issue.detail, icon: issue == .cacheMissing ? "tray" : "exclamationmark.circle",
                       actionLabel: issue == .cacheMissing || issue == .authRequired ? syncLabel : "重试") {
                Task { await model.synchronize() }
            }
        } else {
            StatePanel(title: issue.title, detail: issue.detail, icon: "info.circle")
        }
    }

    private func cacheCaption(_ week: SchoolWeek) -> some View {
        let day = CampusClock.shortDate(CampusClock.day(week.fetchedAt))
        let source = week.isImported ? "手动导入" : "本机缓存"
        let action = week.isImported ? "导入" : "同步"
        return Label("\(source) · \(day) \(CampusClock.clockLabel(week.fetchedAt)) \(action)", systemImage: "internaldrive")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayPicker(_ days: [String], selectedDay: String?) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(days, id: \.self) { day in
                        let selected = day == selectedDay
                        Button {
                            focusedDay = day
                        } label: {
                            TimetableDayLabel(day: day, selected: selected)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 43, minHeight: 49)
                                .background(selected ? appearance.accent.color.opacity(0.17) : PocketStyle.card,
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(day)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedDay, initial: true) { _, day in
                if let day { scroll.scrollTo(day) }
            }
        }
    }

    @ViewBuilder
    private func dayList(_ week: SchoolWeek, selectedDay: String?) -> some View {
        if let day = selectedDay {
            let courses = week.courses(on: day)
            if courses.isEmpty {
                StatePanel(title: "这一天无课", detail: "\(CampusClock.weekday(day)) \(CampusClock.shortDate(day))", icon: "calendar")
            }
            ForEach(courses) { course in
                Button {
                    courseDetail = TimetableGridBlock(firstPeriod: course.firstPeriod, lastPeriod: course.lastPeriod, courses: [course])
                } label: {
                    PocketCard(usesGlass: false) { CourseRow(course: course, time: model.time(for: course)) }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CourseDetailView: View {
    let course: CourseMeeting
    let time: BellTime?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) { CourseDetailCard(course: course, time: time) }
                .navigationTitle("课程详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct CourseGroupView: View {
    let courses: [CourseMeeting]
    let time: (CourseMeeting) -> BellTime?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) {
                VStack(spacing: 14) {
                    ForEach(courses) { CourseDetailCard(course: $0, time: time($0)) }
                }
            }
            .navigationTitle("同一时段课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct CourseDetailCard: View {
    @Environment(\.appearance) private var appearance
    let course: CourseMeeting
    let time: BellTime?

    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "book", tint: CoursePalette.color(for: course, palette: appearance.palette))
                    Text(course.name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                Divider()
                LabeledContent("日期", value: "\(course.day) \(CampusClock.weekday(course.day))")
                LabeledContent("节次", value: course.periods)
                LabeledContent("时间", value: time?.label ?? "时间待确认")
                LabeledContent("地点", value: course.location ?? "校方未提供")
                LabeledContent("教师", value: course.teacher ?? "校方未提供")
                if !course.weeks.isEmpty { LabeledContent("教学周", value: course.weeks) }
            }
        }
    }
}
