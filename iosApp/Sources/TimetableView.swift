import SwiftUI

private enum TimetableLayout: String {
    case automatic, grid, day
}

struct TimetableView: View {
    @Environment(\.appearance) private var appearance
    @Environment(SchoolAccountModel.self) private var account
    let model: TimetableModel
    let planner: LocalPlanner
    let clock: CampusDisplayClock
    let imported: ImportedTimetableStore
    let openAccount: () -> Void
    @Bindable var focusState: TimetableFocusState
    var openLocationOnMap: ((String) -> Void)? = nil

    private var focusedDay: String? {
        get { focusState.focusedDay }
        nonmutating set { focusState.focusedDay = newValue }
    }

    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("timetable.layout") private var layout: TimetableLayout = .automatic
    @State private var courseDetail: TimetableGridBlock?
    @State private var showAgenda = false
    @State private var agendaDay: String?
    @State private var editor: PlannerEditorState?
    @State private var showInfo = false
    @State private var reloadingImported = false
    @State private var importAction: TimetableImportAction?
    @State private var pendingImport: TimetableImportAction?
    @AppStorage("timetable.showImported") private var showImported = false
    @AppStorage("timetable.syncFullSemester") private var syncFullSemester = false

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
        let today = clock.day
        GeometryReader { geometry in
            let width = max(0, min(1120, geometry.size.width - 40))
            let selectedDay = shownWeek.value.flatMap { day(in: $0, today: today) }
            PageScroll(isRootTab: true) {
                VStack(spacing: 14) {
                    pageHeader
                    Picker("显示范围", selection: $displayMode) {
                        Text("全部").tag("all")
                        Text("仅看课程").tag("courses")
                    }.pickerStyle(.segmented)
                    if displayMode != "courses" { agendaCard(day: agendaDay ?? focusedDay ?? today) }
                    controls
                    if !useImported, let progress = model.semesterSyncProgress {
                        semesterProgressCard(progress)
                    } else if !useImported, let summary = model.semesterSyncSummary {
                        semesterSummaryCard(summary)
                    }
                    if !useImported, let issue = model.notice {
                        issuePanel(issue)
                        if EditionViews.online && model.session == .signedOut {
                            Button("使用校方网页登录") { Task { await model.beginLogin(thenSync: true, account: account, useSavedCredentials: false) } }
                        }
                    }
                    if let issue = imported.loadIssue {
                        StatePanel(title: "本机课表读取提示", detail: issue, icon: "exclamationmark.circle")
                    }
                    content(width: max(0, width - 32), today: today, selectedDay: selectedDay)
                }
            }
        }
        .onAppear { if displayMode != "courses" && displayMode != "all" { displayMode = "all" } }
        .onChange(of: displayMode) { _, value in if value == "courses" { showAgenda = false } }
        .timetableImport(imported, requested: $importAction) {
            showImported = true
            focusedDay = nil
            courseDetail = nil
        }
        .sheet(isPresented: $showInfo, onDismiss: {
            importAction = pendingImport
            pendingImport = nil
        }) {
            NavigationStack {
                PageScroll(maxWidth: 600) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("课表按学校数据展示，变更请以学校通知为准。")
                        Text("可切换周网格和日列表；个人日程日期与教学周独立。")
                        Text("可导入 V3 JSON，导入前会校验并请求确认。")
                        if !EditionViews.online { Text(PocketIssue.closedSource.detail) }
                        Button("选择 V3 JSON 文件") { pendingImport = .file; showInfo = false }
                        Button("粘贴 V3 JSON") { pendingImport = .paste; showInfo = false }
                    }
                }
                .navigationTitle("课表说明")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showInfo = false } } }
            }
        }
        .sheet(isPresented: $showAgenda) {
            PlannerAgendaSheet(planner: planner, day: agendaDay ?? focusedDay ?? CampusClock.day(.now))
        }
        .sheet(item: $editor) { state in
            PlannerEditor(model: planner, state: state)
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        }
        .sheet(item: $courseDetail) { block in
            let openMapHandler = openLocationOnMap.map { handler in
                { (location: String) in
                    courseDetail = nil
                    handler(location)
                }
            }
            if block.courses.count == 1, let course = block.courses.first {
                CourseDetailView(course: course, time: model.time(for: course), onOpenMap: openMapHandler)
            } else {
                CourseGroupView(courses: block.courses, time: model.time(for:), onOpenMap: openMapHandler)
            }
        }
        .onChange(of: focusedDay, initial: true) { _, day in
            if let day { agendaDay = day }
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

    private var pageHeader: some View {
        HStack(spacing: 8) {
            CampusPageTitle("课表")
            Spacer(minLength: 0)
            CampusIconButton(icon: "info.circle", label: "课表说明") { showInfo = true }
            CampusIconButton(icon: "person.crop.circle", label: "学校账号", action: openAccount)
            CampusIconButton(
                icon: "arrow.clockwise",
                label: useImported ? "重读导入课表" : (EditionViews.online ? "刷新课表" : "重读本机缓存"),
                spinning: useImported ? reloadingImported : (model.isSyncing || model.isSyncingSemester)
            ) {
                if useImported {
                    guard !reloadingImported else { return }
                    reloadingImported = true
                    Task {
                        defer { reloadingImported = false }
                        await imported.restoreAsync()
                    }
                } else if EditionViews.online {
                    Task {
                        if syncFullSemester {
                            await model.synchronizeSemester(account: account)
                        } else {
                            await model.synchronize(account: account)
                        }
                    }
                } else { Task { await model.reloadCache() } }
            }
            .disabled(useImported ? reloadingImported : !model.allowsWeekActions)
        }
        .pocketGlassGroup()
    }

    private func agendaCard(day: String) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("个人日程").font(.headline)
                    Spacer()
                    Button("新增") { editor = PlannerEditorState(day: day) }.pocketSecondaryButton()
                        .disabled(!planner.canEdit)
                }
                HStack {
                    CampusIconButton(icon: "chevron.left", label: "前一天") { moveAgenda(-1, from: day) }
                    Spacer()
                    Text(CampusClock.longDate(day)).font(.headline)
                    Spacer()
                    CampusIconButton(icon: "chevron.right", label: "后一天") { moveAgenda(1, from: day) }
                }
                if planner.hasRestored {
                    agendaItems(day: day)
                } else {
                    PocketDelayedLoader(isLoading: true) { PocketAgendaSkeleton(rows: 1) }
                }
            }
        }
    }

    @ViewBuilder
    private func agendaItems(day: String) -> some View {
        if let issue = planner.storageIssue {
            Text(issue).font(.footnote).foregroundStyle(.secondary)
        }
        let items = planner.items(on: day)
        if items.isEmpty {
            if planner.storageIssue == nil {
                StatePanel(
                    title: "这一天没有个人日程",
                    detail: "",
                    icon: "calendar",
                    style: .row,
                    actionLabel: planner.canEdit ? "新增" : nil
                ) {
                    editor = PlannerEditorState(day: day)
                }
            }
        } else {
            ForEach(items) { item in
                Button { editor = PlannerEditorState(item: item, day: day) } label: {
                    HStack {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        VStack(alignment: .leading) {
                            Text(item.title).strikethrough(item.isCompleted)
                            if let time = item.scheduleLabel(on: day) {
                                Text(time).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                }.buttonStyle(.plain)
            }
        }
        if !items.isEmpty || !planner.unscheduledItems.isEmpty {
            Button("查看日程与待办") { showAgenda = true }.font(.footnote)
        }
    }

    private func moveAgenda(_ offset: Int, from day: String) {
        guard let next = CampusClock.addingDays(offset, to: day) else { return }
        agendaDay = next
        if shownWeek.value?.days.contains(next) == true { focusedDay = next }
    }

    @ViewBuilder private var controls: some View {
        if imported.hasImportedTimetable || showImported {
            Picker("课表来源", selection: $showImported) {
                Text("校园课表").tag(false)
                Text("导入课表").tag(true)
            }.pickerStyle(.segmented)
        }
        if let info = shownIndex, let selected = shownSelection, let term = info.term(selected.term) {
            PocketCard {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        termPicker(info, selected, term).frame(minWidth: 108)
                        weekControls(selected, term).fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        termPicker(info, selected, term)
                        weekControls(selected, term)
                    }
                }
            }
        }
    }

    private func termPicker(_ info: SchoolIndex, _ selected: WeekSelection, _ term: SchoolTerm) -> some View {
        Menu {
            Picker("学期", selection: termSelection(info: info, selected: selected)) {
                ForEach(info.terms) { Text($0.label).tag($0.id) }
            }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(term.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("共 \(term.totalWeeks) 周").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.primary.opacity(0.06), in: PocketStyle.continuous(PocketStyle.Radius.control))
        }
        .accessibilityLabel("学期")
        .accessibilityValue(term.label)
        .disabled(!useImported && !model.allowsWeekActions)
    }

    private func weekControls(_ selected: WeekSelection, _ term: SchoolTerm) -> some View {
        HStack(spacing: 5) {
            weekArrow("chevron.left", label: "上一周", number: selected.number - 1, term: term)
            Menu {
                Picker("教学周", selection: weekSelection(selected)) {
                    ForEach(1...term.totalWeeks, id: \.self) { Text("第 \($0) 周").tag($0) }
                }
            } label: {
                VStack(spacing: 3) {
                    Text("第 \(selected.number) 周")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let first = CampusClock.addingDays((selected.number - 1) * 7, to: term.startDate),
                       let last = CampusClock.addingDays(6, to: first) {
                        Text("\(CampusClock.shortDate(first)) – \(CampusClock.shortDate(last))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 48)
                .background(Color.primary.opacity(0.06), in: PocketStyle.continuous(PocketStyle.Radius.control))
            }
            .accessibilityLabel("教学周")
            .accessibilityValue("第 \(selected.number) 周")
            .disabled(!useImported && !model.allowsWeekActions)
            weekArrow("chevron.right", label: "下一周", number: selected.number + 1, term: term)
        }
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
        CampusIconButton(icon: icon, label: label) {
            select(WeekSelection(term: term.id, number: number))
        }
        .disabled((!useImported && !model.allowsWeekActions) || !(1...term.totalWeeks).contains(number))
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
                PocketDelayedLoader(isLoading: true) {
                    PocketTimetableGridSkeleton()
                }
            case .failed(let issue):
                issuePanel(issue)
            case .ready(let week):
                let choice = layoutChoice(width: width)
                let markedDays = Set(week.days.filter { !week.courses(on: $0).isEmpty })
                PocketCard {
                  VStack(alignment: .leading, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: PocketStyle.Space.sm) {
                            cacheCaption(week)
                            Picker("课表视图", selection: choice) {
                                Label("周网格", systemImage: "square.grid.3x3").tag(TimetableLayout.grid)
                                Label("日列表", systemImage: "list.bullet").tag(TimetableLayout.day)
                            }
                            .pickerStyle(.segmented)
                            .fixedSize()
                        }
                        VStack(alignment: .leading, spacing: PocketStyle.Space.xs) {
                            cacheCaption(week)
                            Picker("课表视图", selection: choice) {
                                Label("周网格", systemImage: "square.grid.3x3").tag(TimetableLayout.grid)
                                Label("日列表", systemImage: "list.bullet").tag(TimetableLayout.day)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    if !week.hasCourses {
                        dayPicker(week.days, selectedDay: selectedDay, marked: markedDays, today: today)
                        StatePanel(title: "本周无课", detail: "本机已保存本周完整的七天。", icon: "calendar.badge.checkmark", style: .embedded)
                    } else if choice.wrappedValue == .grid {
                        TimetableGrid(week: week, availableWidth: width, today: today, selectedDay: selectedDay,
                                      time: model.time(for:), selectDay: { selectDay($0) }, showDetails: { courseDetail = $0 })
                    } else {
                        dayPicker(week.days, selectedDay: selectedDay, marked: markedDays, today: today)
                        dayList(week, selectedDay: selectedDay)
                    }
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
        } else if issue == .cacheMissing && !useImported && EditionViews.online {
            PocketCard {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        PocketIconBadge(icon: "tray")
                        Text(issue.title)
                    }
                    .font(.headline)
                    Text("保存学校账号后同步课表，或导入 V3 课表。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button(syncFullSemester ? "同步整学期课表" : "同步课表") {
                            Task {
                                if syncFullSemester {
                                    await model.synchronizeSemester(account: account)
                                } else {
                                    await model.synchronize(account: account)
                                }
                            }
                        }
                        .pocketPrimaryButton()
                        Button(syncFullSemester ? "仅同步本周" : "同步整学期") {
                            Task {
                                if syncFullSemester {
                                    await model.synchronize(account: account)
                                } else {
                                    await model.synchronizeSemester(account: account)
                                }
                            }
                        }
                        .pocketSecondaryButton()
                    }
                    .disabled(!model.allowsWeekActions)
                }
            }
        } else if issue == .cacheMissing && !useImported {
            StatePanel(title: issue.title, detail: "请导入 V3 课表。校园课表在线同步已按安全要求闭源。", icon: "tray",
                       actionLabel: "导入课表") { showInfo = true }
        } else {
            StatePanel(title: issue.title, detail: issue.detail, icon: "info.circle")
        }
    }

    private func semesterProgressCard(_ progress: TimetableModel.SemesterSyncProgress) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("正在同步 \(progress.termLabel)（第 \(progress.currentWeek) 周 · \(progress.completedWeeks)/\(progress.totalWeeks)）")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Button("停止") { model.cancelSemesterSync() }
                        .font(.subheadline.weight(.medium))
                }
                ProgressView(value: Double(progress.completedWeeks), total: Double(max(1, progress.totalWeeks)))
            }
        }
    }

    private func semesterSummaryCard(_ summary: TimetableModel.SemesterSyncSummary) -> some View {
        PocketCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: summary.failure == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(summary.failure == nil ? Color.accentColor : .orange)
                Text(summary.summaryText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("关闭") { model.clearSemesterSyncSummary() }
                    .font(.footnote)
            }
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

    private func selectDay(_ day: String) {
        agendaDay = day
        focusedDay = day
    }

    private func dayPicker(_ days: [String], selectedDay: String?, marked: Set<String>, today: String) -> some View {
        CampusWeekStrip(days: days, selection: selectedDay, marked: marked, today: today) { selectDay($0) }
    }

    @ViewBuilder
    private func dayList(_ week: SchoolWeek, selectedDay: String?) -> some View {
        if let day = selectedDay {
            let courses = week.courses(on: day)
            if courses.isEmpty {
                StatePanel(title: "这一天无课", detail: "\(CampusClock.weekday(day)) \(CampusClock.shortDate(day))", icon: "calendar", style: .embedded)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(courses.enumerated()), id: \.element.id) { index, course in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 14)
                        }
                        Button {
                            courseDetail = TimetableGridBlock(firstPeriod: course.firstPeriod, lastPeriod: course.lastPeriod, courses: [course])
                        } label: {
                            CourseRow(course: course, time: model.time(for: course))
                                .padding(.vertical, PocketStyle.Space.sm)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.99))
                    }
                }
            }
        }
    }
}

struct CourseDetailView: View {
    let course: CourseMeeting
    let time: BellTime?
    var onOpenMap: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) {
                CourseDetailCard(course: course, time: time, onOpenMap: onOpenMap)
            }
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
    var onOpenMap: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) {
                VStack(spacing: 14) {
                    ForEach(courses) { CourseDetailCard(course: $0, time: time($0), onOpenMap: onOpenMap) }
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
    @Environment(\.dismiss) private var dismiss
    let course: CourseMeeting
    let time: BellTime?
    var onOpenMap: ((String) -> Void)? = nil

    var body: some View {
        let tint = CoursePalette.color(for: course, palette: appearance.palette)
        PocketCard {
            VStack(alignment: .leading, spacing: PocketStyle.Space.md) {
                HStack(alignment: .center, spacing: PocketStyle.Space.sm) {
                    PocketIconBadge(icon: "book", tint: tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(course.name)
                            .font(.title3.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        if !course.weeks.isEmpty {
                            Text(course.weeks)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading),
                    ],
                    alignment: .leading,
                    spacing: PocketStyle.Space.sm
                ) {
                    detailFact("日期", value: "\(course.day) \(CampusClock.weekday(course.day))")
                    detailFact("节次", value: course.periods)
                    detailFact("时间", value: time?.label ?? "时间待确认")
                    detailFact("教师", value: course.teacher ?? "校方未提供")
                }
                Divider()
                VStack(alignment: .leading, spacing: PocketStyle.Space.xs) {
                    detailFact("地点", value: course.location ?? "校方未提供")
                    if let location = course.location?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !location.isEmpty,
                       let onOpenMap {
                        Button {
                            dismiss()
                            onOpenMap(location)
                        } label: {
                            Label("在校园地图查看", systemImage: "map")
                        }
                        .pocketSecondaryButton()
                    }
                }
            }
        }
    }

    private func detailFact(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
