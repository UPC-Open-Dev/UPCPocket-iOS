import SwiftUI

private enum TimetableLayout: String {
    case automatic, grid, day
}

private struct CustomCourseSheetState: Identifiable {
    let id = UUID()
    let editing: CustomTimetableCourse?
}

struct TimetableView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.homeworkStore) private var homeworkStore
    @Environment(SchoolAccountModel.self) private var account
    let model: TimetableModel
    let planner: LocalPlanner
    let clock: CampusDisplayClock
    let imported: ImportedTimetableStore
    let openAccount: () -> Void
    @Bindable var focusState: TimetableFocusState
    var openLocationOnMap: ((String) -> Void)? = nil
    var openCourseEval: ((String, Bool) -> Void)? = nil
    var customCourses: CustomTimetableCourseStore = .inMemory()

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
    @State private var homeworkEditor: LearningAssignmentEditorState?
    @State private var customSheet: CustomCourseSheetState?
    @State private var pendingDeleteCustom: CustomTimetableCourse?
    @State private var fallbackSelection: WeekSelection?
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

    private var effectiveIndex: SchoolIndex {
        BuiltInTimetableTerms.mergedIndex(from: shownIndex)
    }

    private func resolvedSelection(today: String) -> WeekSelection? {
        if let shownSelection, effectiveIndex.contains(shownSelection) {
            return shownSelection
        }
        if let fallbackSelection, effectiveIndex.contains(fallbackSelection) {
            return fallbackSelection
        }
        return effectiveIndex.suggestedWeek(on: today)
            ?? effectiveIndex.terms.first.map { WeekSelection(term: $0.id, number: 1) }
    }

    var body: some View {
        let today = clock.day
        let currentIndex = effectiveIndex
        let currentSelection = resolvedSelection(today: today)
        let currentTerm = currentSelection.flatMap { currentIndex.term($0.term) }
        let baseWeek: SchoolWeek? = {
            guard case .ready(let week) = shownWeek else { return nil }
            if let currentSelection, week.selection != currentSelection { return nil }
            return week
        }()
        let mergedWeek: SchoolWeek? = {
            guard let currentSelection, let currentTerm else { return baseWeek }
            return mergeSchoolWeek(
                base: baseWeek,
                term: currentTerm,
                selection: currentSelection,
                customCourses: customCourses.courses,
                onlyCustom: displayMode == "custom"
            )
        }()
        let weekConflicts: [TimetableCourseConflict] = {
            guard displayMode != "custom",
                  let baseWeek,
                  let currentTerm else { return [] }
            return detectCustomCourseConflicts(
                officialMeetings: baseWeek.courses,
                customCourses: customCourses.courses,
                term: currentTerm,
                week: baseWeek.selection.number,
                days: baseWeek.days
            )
        }()
        GeometryReader { geometry in
            let width = max(0, min(1120, geometry.size.width - 24))
            let selectedDay = mergedWeek.flatMap { day(in: $0, today: today) }
            PageScroll(horizontalPadding: 12, isRootTab: true) {
                VStack(spacing: 14) {
                    pageHeader
                    PocketSegmentedControl(
                        displayModeSegments,
                        selection: $displayMode,
                        showCheckmark: true
                    )
                    if displayMode == "all" { agendaCard(day: agendaDay ?? focusedDay ?? today) }
                    controls(index: currentIndex, selected: currentSelection, showControls: shownSelection != nil || customCourses.hasCourses || displayMode == "custom")
                    if let issue = customCourses.storageIssue {
                        StatePanel(title: "本机自建课程提示", detail: issue, icon: "exclamationmark.circle")
                    }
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
                    if !weekConflicts.isEmpty {
                        TimetableConflictBanner(
                            conflicts: weekConflicts,
                            onDeleteCourse: { id in
                                if let course = customCourses.course(id: id) {
                                    pendingDeleteCustom = course
                                }
                            },
                            onRemoveWeek: { id, week in
                                if customCourses.removeWeek(id: id, week: week) {
                                    PocketHaptics.selection()
                                    toastCenter.showStatus("已移除第 \(week) 周")
                                }
                            },
                            onKeepBoth: { id, signature in
                                if customCourses.ignoreConflict(id: id, signature: signature) {
                                    PocketHaptics.selection()
                                    toastCenter.showStatus("已保留两者并忽略该冲突提示")
                                }
                            }
                        )
                    }
                    content(
                        width: max(0, width - 12),
                        today: today,
                        selectedDay: selectedDay,
                        mergedWeek: mergedWeek,
                        baseWeekMissing: baseWeek == nil
                    )
                }
            }
        }
        .onAppear {
            if displayMode != "courses" && displayMode != "all" && displayMode != "custom" {
                displayMode = "all"
            }
        }
        .onChange(of: displayMode) { _, value in if value != "all" { showAgenda = false } }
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
                        Text("官方课表保持只读，变更请以学校通知为准；可在本机手动添加自建课程，换号或官方同步均保留。")
                        Text("若自建课程与官方同步课程时间重叠或疑似重复，课表顶部会温和提示并由你决定删除、移除冲突周或保留两者。")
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
        .sheet(item: $homeworkEditor) { state in
            LearningAssignmentEditorSheet(
                store: homeworkStore,
                state: state,
                courseSuggestions: baseWeek?.courses.filter { !$0.isCustom }.map(\.name) ?? [],
                onDeleted: { deleted in
                    toastCenter.showUndo("已删除作业「\(deleted.item.title)」") {
                        _ = homeworkStore.restoreDeleted(deleted)
                    }
                }
            )
        }
        .sheet(item: $customSheet) { state in
            TimetableCustomCourseSheet(
                editing: state.editing,
                availableTerms: currentIndex.terms,
                initialTerm: currentTerm,
                initialWeek: currentSelection?.number,
                bellTime: model.time(for:),
                onSave: { draft in
                    let saved = customCourses.save(draft: draft, editingID: state.editing?.id)
                    if let saved {
                        PocketHaptics.success()
                        toastCenter.showStatus(state.editing == nil ? "已添加自建课程" : "已保存自建课程")
                        if shownSelection == nil {
                            fallbackSelection = WeekSelection(term: saved.termID, number: saved.weeks.first ?? 1)
                        }
                    }
                },
                onDelete: { id in
                    if customCourses.delete(id: id) {
                        PocketHaptics.warning()
                        toastCenter.showStatus("已删除自建课程", icon: "trash")
                    }
                }
            )
        }
        .alert(
            "删除自建课程？",
            isPresented: Binding(get: { pendingDeleteCustom != nil }, set: { if !$0 { pendingDeleteCustom = nil } }),
            presenting: pendingDeleteCustom
        ) { course in
            Button("取消", role: .cancel) { pendingDeleteCustom = nil }
            Button("删除", role: .destructive) {
                pendingDeleteCustom = nil
                if customCourses.delete(id: course.id) {
                    courseDetail = nil
                    PocketHaptics.warning()
                    toastCenter.showStatus("已删除自建课程", icon: "trash")
                }
            }
        } message: { course in
            Text("将从本机课表、首页和桌面组件移除「\(course.courseName)」，不影响学校官方课程。")
        }
        .sheet(item: $courseDetail) { block in
            let openMapHandler = openLocationOnMap.map { handler in
                { (location: String) in
                    courseDetail = nil
                    handler(location)
                }
            }
            let editHandler: (CustomTimetableCourse) -> Void = { course in
                courseDetail = nil
                customSheet = CustomCourseSheetState(editing: course)
            }
            let deleteHandler: (String) -> Void = { id in
                courseDetail = nil
                if customCourses.delete(id: id) {
                    PocketHaptics.warning()
                    toastCenter.showStatus("已删除自建课程", icon: "trash")
                }
            }
            let lookupHandler: (String) -> CustomTimetableCourse? = { id in
                customCourses.course(id: id)
            }
            if block.courses.count == 1, let course = block.courses.first {
                CourseDetailView(
                    course: course,
                    time: model.time(for: course),
                    onOpenMap: openMapHandler,
                    onOpenCourseEval: openCourseEval.map { handler in
                        { query, courseOnly in
                            courseDetail = nil
                            handler(query, courseOnly)
                        }
                    },
                    lookupCustomCourse: lookupHandler,
                    onEditCustom: editHandler,
                    onDeleteCustom: deleteHandler
                )
            } else {
                CourseGroupView(
                    courses: block.courses,
                    time: model.time(for:),
                    onOpenMap: openMapHandler,
                    onOpenCourseEval: openCourseEval.map { handler in
                        { query, courseOnly in
                            courseDetail = nil
                            handler(query, courseOnly)
                        }
                    },
                    lookupCustomCourse: lookupHandler,
                    onEditCustom: editHandler,
                    onDeleteCustom: deleteHandler
                )
            }
        }
        .onChange(of: focusedDay, initial: true) { _, day in
            if let day { agendaDay = day }
        }
        .onChange(of: imported.revision) { _, _ in courseDetail = nil }
        .onChange(of: model.cacheRevision) { _, _ in courseDetail = nil }
        .onChange(of: customCourses.revision) { _, _ in courseDetail = nil }
        .onChange(of: shownSelection) { _, _ in courseDetail = nil }
        .onChange(of: useImported) { _, _ in
            focusedDay = nil
            courseDetail = nil
        }
        .onChange(of: model.session) { _, session in
            if session.isChanging || session == .cleanupRequired { courseDetail = nil }
        }
    }

    private var displayModeSegments: [PocketSegmentedControl<String>.Segment] {
        var list = [
            PocketSegmentedControl<String>.Segment(option: "all", title: "全部"),
            PocketSegmentedControl<String>.Segment(option: "courses", title: "仅看课程"),
        ]
        if customCourses.hasCourses || displayMode == "custom" {
            list.append(.init(option: "custom", title: "仅自定义"))
        }
        return list
    }

    private var pageHeader: some View {
        HStack(spacing: 8) {
            CampusPageTitle("课表")
            Spacer(minLength: 0)
            PocketHeaderPillBar {
                headerPillIcon("plus", label: "添加自定义课程") {
                    customSheet = CustomCourseSheetState(editing: nil)
                }
                .disabled(model.session.isChanging || model.session == .cleanupRequired)

                headerPillIcon("info.circle", label: "课表说明") {
                    showInfo = true
                }

                headerPillIcon("person.crop.circle", label: "学校账号", action: openAccount)

                headerPillIcon(
                    "arrow.clockwise",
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
        }
    }

    private func headerPillIcon(
        _ icon: String,
        label: String,
        spinning: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            PocketHaptics.impactLight()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: spinning)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
        .accessibilityLabel(label)
    }

    private func agendaCard(day: String) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("个人日程").font(.headline)
                    Spacer()
                    Button("新增") { editor = PlannerEditorState(day: day) }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(appearance.resolvedAccentColor)
                        .disabled(!planner.canEdit)
                }
                HStack {
                    Button { moveAgenda(-1, from: day) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("前一天")
                    Spacer()
                    Text(CampusClock.longDate(day)).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { moveAgenda(1, from: day) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("后一天")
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
        let dueHomework = homeworkStore.itemsDue(on: day)
        if items.isEmpty && dueHomework.isEmpty {
            if planner.storageIssue == nil {
                Text("这一天没有个人日程。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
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
            ForEach(dueHomework) { item in
                Button { homeworkEditor = LearningAssignmentEditorState(editing: item, defaultDay: day) } label: {
                    HStack {
                        Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                        VStack(alignment: .leading) {
                            Text(item.title).strikethrough(item.completed)
                            Text("作业 · \(item.metaLabel)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }.buttonStyle(.plain)
            }
        }
        if !items.isEmpty || !dueHomework.isEmpty || !planner.unscheduledItems.isEmpty || !homeworkStore.pendingItems.isEmpty {
            Button("查看日程与待办") { showAgenda = true }.font(.footnote)
        }
    }

    private func moveAgenda(_ offset: Int, from day: String) {
        guard let next = CampusClock.addingDays(offset, to: day) else { return }
        agendaDay = next
        if shownWeek.value?.days.contains(next) == true { focusedDay = next }
    }

    @ViewBuilder
    private func controls(index: SchoolIndex, selected: WeekSelection?, showControls: Bool) -> some View {
        if imported.hasImportedTimetable || showImported {
            Picker("课表来源", selection: $showImported) {
                Text("校园课表").tag(false)
                Text("导入课表").tag(true)
            }.pickerStyle(.segmented)
        }
        if showControls, let selected, let term = index.term(selected.term) {
            PocketCard(horizontalPadding: 12, verticalPadding: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        termPicker(index, selected, term).layoutPriority(0)
                        Spacer(minLength: 4)
                        weekControls(selected, term)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        termPicker(index, selected, term)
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
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(term.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.resolvedAccentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("共 \(term.totalWeeks) 周")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.resolvedAccentColor)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 40, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("学期")
        .accessibilityValue(term.label)
        .disabled(!useImported && !model.allowsWeekActions)
    }

    private func weekControls(_ selected: WeekSelection, _ term: SchoolTerm) -> some View {
        HStack(spacing: 0) {
            weekArrow("chevron.left", label: "上一周", number: selected.number - 1, term: term)
            Menu {
                Picker("教学周", selection: weekSelection(selected)) {
                    ForEach(1...term.totalWeeks, id: \.self) { Text("第 \($0) 周").tag($0) }
                }
            } label: {
                VStack(spacing: 2) {
                    Text("第 \(selected.number) 周")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.resolvedAccentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let first = CampusClock.addingDays((selected.number - 1) * 7, to: term.startDate),
                       let last = CampusClock.addingDays(6, to: first) {
                        Text("\(CampusClock.compactDate(first))–\(CampusClock.compactDate(last))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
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
        if useImported {
            if imported.index?.contains(selection) == true { imported.select(selection) }
            else { fallbackSelection = selection }
        } else if model.index.value?.contains(selection) == true {
            Task { await model.select(selection) }
        } else {
            fallbackSelection = selection
        }
    }

    private func weekArrow(_ icon: String, label: String, number: Int, term: SchoolTerm) -> some View {
        let disabled = (!useImported && !model.allowsWeekActions) || !(1...term.totalWeeks).contains(number)
        return Button {
            PocketHaptics.selection()
            select(WeekSelection(term: term.id, number: number))
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary)
                .frame(width: 30, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(disabled)
    }

    @ViewBuilder
    private func content(
        width: CGFloat,
        today: String,
        selectedDay: String?,
        mergedWeek: SchoolWeek?,
        baseWeekMissing: Bool
    ) -> some View {
        let showingCustomOnly = displayMode == "custom" || (baseWeekMissing && customCourses.hasCourses)
        if !showingCustomOnly && useImported && !imported.hasRestored {
            BusyPanel(title: "正在读取导入课表")
        } else if !showingCustomOnly && useImported && !imported.hasImportedTimetable {
            StatePanel(title: imported.loadIssue == nil ? "未找到导入课表" : "导入课表读取失败", detail: imported.loadIssue ?? "请重新导入或切换到校园课表。", icon: "tray")
        } else if !showingCustomOnly, case .loading = shownWeek {
            PocketDelayedLoader(isLoading: true) {
                PocketTimetableGridSkeleton()
            }
        } else if !showingCustomOnly, case .idle = shownWeek {
            PocketDelayedLoader(isLoading: true) {
                PocketTimetableGridSkeleton()
            }
        } else if !showingCustomOnly, case .failed(let issue) = shownWeek {
            issuePanel(issue)
        } else if let week = mergedWeek {
            let choice = layoutChoice(width: width)
            let markedDays = Set(week.days.filter { !week.courses(on: $0).isEmpty })
            if baseWeekMissing && displayMode != "custom" {
                PocketCard {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(appearance.resolvedAccentColor)
                        Text("未同步官方课表 · 当前仅显示本机自建课程")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if !useImported && EditionViews.online {
                            Button("同步") {
                                Task { await model.synchronize(account: account) }
                            }
                            .font(.footnote.weight(.medium))
                            .disabled(!model.allowsWeekActions)
                        } else if !useImported {
                            Button("导入") { showInfo = true }
                                .font(.footnote.weight(.medium))
                        }
                    }
                }
            }
            PocketCard(horizontalPadding: 6, verticalPadding: 12) {
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    cacheCaption(week, customOnly: showingCustomOnly && baseWeekMissing)
                    Button {
                        PocketHaptics.selection()
                        choice.wrappedValue = choice.wrappedValue == .grid ? .day : .grid
                    } label: {
                        Image(systemName: choice.wrappedValue == .grid ? "list.bullet" : "square.grid.3x3")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(appearance.resolvedAccentColor)
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.wrappedValue == .grid ? "切换到日列表" : "切换到周网格")
                }
                .padding(.horizontal, 10)
                if !week.hasCourses {
                    VStack(alignment: .leading, spacing: 10) {
                        dayPicker(week.days, selectedDay: selectedDay, marked: markedDays, today: today)
                        if displayMode == "custom" {
                            StatePanel(
                                title: "本周无自建课程",
                                detail: "点右上角「＋」添加仅保存于本机的自定义课程。",
                                icon: "calendar.badge.plus",
                                style: .embedded,
                                actionLabel: "添加自定义课程"
                            ) {
                                customSheet = CustomCourseSheetState(editing: nil)
                            }
                        } else {
                            StatePanel(title: "本周无课", detail: "本机已保存本周完整的七天。", icon: "calendar.badge.checkmark", style: .embedded)
                        }
                    }
                    .padding(.horizontal, 10)
                } else if choice.wrappedValue == .grid {
                    TimetableGrid(week: week, availableWidth: width, today: today, selectedDay: selectedDay,
                                  time: model.time(for:), selectDay: { selectDay($0) }, showDetails: { courseDetail = $0 })
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        dayPicker(week.days, selectedDay: selectedDay, marked: markedDays, today: today)
                        dayList(week, selectedDay: selectedDay)
                    }
                    .padding(.horizontal, 10)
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
                    Text("保存学校账号后同步课表，导入 V3 课表，或先添加本机自建课程。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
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
                            .disabled(!model.allowsWeekActions)
                            Button("添加自定义课程") {
                                customSheet = CustomCourseSheetState(editing: nil)
                            }
                            .pocketSecondaryButton()
                        }
                        VStack(alignment: .leading, spacing: 8) {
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
                            .disabled(!model.allowsWeekActions)
                            Button("添加自定义课程") {
                                customSheet = CustomCourseSheetState(editing: nil)
                            }
                            .pocketSecondaryButton()
                        }
                    }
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
                    .disabled(!model.allowsWeekActions)
                }
            }
        } else if issue == .cacheMissing && !useImported {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    StatePanel(title: issue.title, detail: "可导入 V3 课表或添加本机自建课程。校园课表在线同步已按安全要求闭源。", icon: "tray", style: .embedded)
                    HStack(spacing: 10) {
                        Button("导入课表") { showInfo = true }.pocketPrimaryButton()
                        Button("添加自定义课程") {
                            customSheet = CustomCourseSheetState(editing: nil)
                        }
                        .pocketSecondaryButton()
                    }
                }
            }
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

    private func cacheCaption(_ week: SchoolWeek, customOnly: Bool = false) -> some View {
        let caption: String
        let badgeTitle: String
        let badgeTint: Color
        if customOnly {
            caption = "本机自建课程（换号保留）"
            badgeTitle = "自建课程"
            badgeTint = appearance.resolvedAccentColor
        } else {
            let day = CampusClock.shortDate(CampusClock.day(week.fetchedAt))
            let source = week.isImported ? "手动导入" : "本机缓存"
            caption = "\(source) · \(day) \(CampusClock.clockLabel(week.fetchedAt))"
            badgeTitle = source
            badgeTint = week.isImported ? .teal : .purple
        }
        return HStack(spacing: 8) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(badgeTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.92))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(badgeTint.opacity(0.36), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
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
    var onOpenCourseEval: ((String, Bool) -> Void)? = nil
    var lookupCustomCourse: ((String) -> CustomTimetableCourse?)? = nil
    var onEditCustom: ((CustomTimetableCourse) -> Void)? = nil
    var onDeleteCustom: ((String) -> Void)? = nil
    var onManageCustomInTimetable: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) {
                CourseDetailCard(
                    course: course,
                    time: time,
                    onOpenMap: onOpenMap,
                    onOpenCourseEval: onOpenCourseEval,
                    lookupCustomCourse: lookupCustomCourse,
                    onEditCustom: onEditCustom,
                    onDeleteCustom: onDeleteCustom,
                    onManageCustomInTimetable: onManageCustomInTimetable
                )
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
    var onOpenCourseEval: ((String, Bool) -> Void)? = nil
    var lookupCustomCourse: ((String) -> CustomTimetableCourse?)? = nil
    var onEditCustom: ((CustomTimetableCourse) -> Void)? = nil
    var onDeleteCustom: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 600) {
                VStack(spacing: 14) {
                    ForEach(courses) {
                        CourseDetailCard(
                            course: $0,
                            time: time($0),
                            onOpenMap: onOpenMap,
                            onOpenCourseEval: onOpenCourseEval,
                            lookupCustomCourse: lookupCustomCourse,
                            onEditCustom: onEditCustom,
                            onDeleteCustom: onDeleteCustom
                        )
                    }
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
    var onOpenCourseEval: ((String, Bool) -> Void)? = nil
    var lookupCustomCourse: ((String) -> CustomTimetableCourse?)? = nil
    var onEditCustom: ((CustomTimetableCourse) -> Void)? = nil
    var onDeleteCustom: ((String) -> Void)? = nil
    var onManageCustomInTimetable: (() -> Void)? = nil

    @State private var confirmDelete = false

    var body: some View {
        let tint = CoursePalette.color(for: course, palette: appearance.palette)
        let customModel = course.customCourseID.flatMap { lookupCustomCourse?($0) }
        PocketCard {
            VStack(alignment: .leading, spacing: PocketStyle.Space.md) {
                HStack(alignment: .center, spacing: PocketStyle.Space.sm) {
                    PocketIconBadge(icon: "book", tint: tint)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(course.name)
                                .font(.title3.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            if course.isCustom {
                                Text("自建")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(tint.opacity(0.14), in: Capsule())
                                    .foregroundStyle(tint)
                            }
                        }
                        if course.isCustom {
                            Text("本机自定义课程（换号保留）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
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
                    detailFact("教师", value: course.teacher ?? (course.isCustom ? "未填写" : "校方未提供"))
                }
                Divider()
                VStack(alignment: .leading, spacing: PocketStyle.Space.xs) {
                    detailFact("地点", value: course.location ?? (course.isCustom ? "未填写" : "校方未提供"))
                    if let note = course.customNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        detailFact("备注", value: note)
                    }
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
                    if !course.isCustom, let onOpenCourseEval {
                        let teacherQuery = course.teacher?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let targetQuery = teacherQuery.isEmpty ? course.name : teacherQuery
                        let courseOnly = teacherQuery.isEmpty
                        if !targetQuery.isEmpty {
                            Button {
                                dismiss()
                                onOpenCourseEval(targetQuery, courseOnly)
                            } label: {
                                Label("查课程评价", systemImage: "star.bubble")
                            }
                            .pocketSecondaryButton()
                        }
                    }
                }
                if course.isCustom && (customModel != nil || onManageCustomInTimetable != nil) {
                    Divider()
                    HStack(spacing: 10) {
                        if let customModel, let onEditCustom {
                            Button("编辑") {
                                onEditCustom(customModel)
                            }
                            .pocketPrimaryButton()
                        }
                        if let customModel, onDeleteCustom != nil {
                            Button("删除", role: .destructive) {
                                confirmDelete = true
                            }
                            .pocketSecondaryButton(tint: .red)
                        }
                        if let onManageCustomInTimetable {
                            Button("去课表管理") {
                                onManageCustomInTimetable()
                            }
                            .pocketSecondaryButton()
                        }
                    }
                }
            }
        }
        .alert("删除自建课程？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let customModel {
                    onDeleteCustom?(customModel.id)
                }
            }
        } message: {
            if let customModel {
                Text("将从本机课表、首页和桌面组件移除「\(customModel.courseName)」，不影响学校官方课程。")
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
