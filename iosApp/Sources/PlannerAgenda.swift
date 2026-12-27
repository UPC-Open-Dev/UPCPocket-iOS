import Observation
import SwiftUI
import UIKit

struct PlannerAgenda: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.homeworkStore) private var homeworkStore
    @Environment(\.openURL) private var openURL
    let model: LocalPlanner
    let day: String
    private let openTodos: (() -> Void)?
    var courseSuggestions: [String] = []
    @State private var editor: PlannerEditorState?
    @State private var homeworkEditor: LearningAssignmentEditorState?
    @State private var showTodos: Bool
    @State private var selectedDay: String
    @State private var completedExpanded = false
    @State private var listIssue: String?

    init(
        model: LocalPlanner,
        day: String,
        initialTodos: Bool = false,
        courseSuggestions: [String] = [],
        openTodos: (() -> Void)? = nil
    ) {
        self.model = model
        self.day = day
        self.courseSuggestions = courseSuggestions
        self.openTodos = openTodos
        _selectedDay = State(initialValue: day)
        _showTodos = State(initialValue: initialTodos)
    }

    private var weekDays: [String] {
        guard let date = CampusClock.date(selectedDay) else { return [] }
        let weekday = CampusClock.calendar.component(.weekday, from: date)
        guard let first = CampusClock.addingDays(1 - weekday, to: selectedDay) else { return [] }
        return (0..<7).compactMap { CampusClock.addingDays($0, to: first) }
    }

    var body: some View {
        let scheduled = model.items(on: selectedDay)
        let dueHomework = homeworkStore.itemsDue(on: selectedDay)
        let overdueHomework = selectedDay == CampusClock.day(.now) ? homeworkStore.overdueItems(before: selectedDay) : []
        let overdue = selectedDay == CampusClock.day(.now) ? model.overdueItems(before: selectedDay) : []
        let unscheduled = model.unscheduledItems
        return LazyVStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("日程待办").font(.headline)
                Spacer()
                Button(showTodos ? "当天安排" : "全部待办") {
                    if let openTodos { openTodos() }
                    else { showTodos.toggle() }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appearance.resolvedAccentColor)
                Menu {
                    Button("新增日程", systemImage: "calendar") {
                        editor = PlannerEditorState(day: selectedDay, newTodo: false)
                    }
                    Button("新增待办", systemImage: "checkmark.circle") {
                        editor = PlannerEditorState(day: selectedDay, newTodo: true)
                    }
                    Button("新增作业", systemImage: "book") {
                        homeworkEditor = LearningAssignmentEditorState(editing: nil, defaultDay: selectedDay)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("添加")
            }
            .padding(.trailing, -8)
            if !showTodos {
                HStack {
                    Button { moveWeek(-7) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一周")
                    Spacer()
                    VStack(spacing: 2) {
                        Text(weekMonthRangeTitle)
                            .font(.subheadline.weight(.semibold))
                        Text("今天 · \(CampusClock.shortDate(CampusClock.day(.now)).replacingOccurrences(of: "/", with: "月"))日")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { moveWeek(7) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("下一周")
                }
                agendaWeekStrip
            }
            if !model.hasRestored {
                PocketDelayedLoader(isLoading: true) { PocketAgendaSkeleton() }
            } else if showTodos {
                todoList
            } else {
                if let issue = model.storageIssue ?? listIssue ?? homeworkStore.storageIssue {
                    Text(issue).foregroundStyle(.red)
                }
                Text("日程").font(.subheadline.weight(.semibold))
                if scheduled.isEmpty && dueHomework.isEmpty {
                    Text("这天没有日程。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !scheduled.isEmpty {
                    ForEach(scheduled) { row($0) }
                }
                if !dueHomework.isEmpty {
                    Text("当天作业").font(.subheadline.weight(.semibold))
                    ForEach(dueHomework) { homeworkRow($0) }
                }
                if !overdue.isEmpty || !overdueHomework.isEmpty {
                    Text("往日未完成").font(.subheadline.weight(.semibold))
                    ForEach(overdue) { row($0) }
                    ForEach(overdueHomework) { homeworkRow($0) }
                }
                if !unscheduled.isEmpty {
                    Text("未排期").font(.subheadline.weight(.semibold))
                    ForEach(unscheduled) { row($0) }
                } else if overdue.isEmpty && overdueHomework.isEmpty {
                    HStack {
                        Text("暂无待办").foregroundStyle(.secondary)
                        Spacer()
                        Button("添加一条") { editor = PlannerEditorState(day: selectedDay, newTodo: true) }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(appearance.resolvedAccentColor)
                    }.font(.subheadline)
                }
            }
        }
        .onChange(of: day) { _, value in selectedDay = value }
        .sheet(item: $editor) { state in
            PlannerEditor(model: model, state: state)
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        }
        .sheet(item: $homeworkEditor) { state in
            LearningAssignmentEditorSheet(
                store: homeworkStore,
                state: state,
                courseSuggestions: courseSuggestions,
                onDeleted: { deleted in
                    toastCenter.showUndo("已删除作业「\(deleted.item.title)」") {
                        _ = homeworkStore.restoreDeleted(deleted)
                    }
                }
            )
        }
    }

    private var weekMonthRangeTitle: String {
        guard let firstRaw = weekDays.first, let lastRaw = weekDays.last,
              let firstDate = CampusClock.date(firstRaw), let lastDate = CampusClock.date(lastRaw) else {
            return CampusClock.longDate(selectedDay)
        }
        let firstComps = CampusClock.calendar.dateComponents([.year, .month], from: firstDate)
        let lastComps = CampusClock.calendar.dateComponents([.year, .month], from: lastDate)
        let fy = firstComps.year ?? 0, fm = firstComps.month ?? 0
        let ly = lastComps.year ?? 0, lm = lastComps.month ?? 0
        if fy == ly && fm == lm {
            return "\(fy)年\(fm)月"
        }
        if fy == ly {
            return "\(fy)年\(fm)–\(lm)月"
        }
        return "\(fy)年\(fm)月–\(ly)年\(lm)月"
    }

    private var agendaWeekStrip: some View {
        let marked = Set(weekDays.filter { !model.items(on: $0).isEmpty || !homeworkStore.itemsDue(on: $0).isEmpty })
        let todayDay = CampusClock.day(.now)
        return HStack(spacing: 2) {
            ForEach(weekDays, id: \.self) { day in
                let selected = day == selectedDay
                let isToday = day == todayDay
                let hasItem = marked.contains(day)
                Button {
                    PocketHaptics.selection()
                    selectedDay = day
                } label: {
                    VStack(spacing: 4) {
                        Text(CampusClock.weekday(day).dropFirst())
                            .font(.caption.weight(.medium))
                            .foregroundStyle(selected || isToday ? appearance.resolvedAccentColor : Color.secondary)
                        ZStack {
                            if selected {
                                Circle()
                                    .fill(scheme == .dark ? appearance.resolvedAccentColor : appearance.resolvedSelectionColor)
                                    .frame(width: 34, height: 34)
                            } else if isToday {
                                Circle()
                                    .strokeBorder(appearance.resolvedAccentColor.opacity(0.5), lineWidth: 1)
                                    .frame(width: 34, height: 34)
                            }
                            Text(Int(day.suffix(2)).map(String.init) ?? day)
                                .font(.subheadline.weight(selected ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(selected ? (scheme == .dark ? Color(red: 0.08, green: 0.16, blue: 0.28) : Color.white) : Color.primary)
                        }
                        .frame(width: 34, height: 34)
                        Circle()
                            .fill(hasItem ? appearance.resolvedAccentColor : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CampusClock.longDate(day))
                .accessibilityValue(hasItem ? "有安排" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func moveWeek(_ days: Int) {
        if let date = CampusClock.addingDays(days, to: selectedDay) { selectedDay = date }
    }

    private var todoList: some View {
        let pending = model.todoItems(completed: false)
        let completed = model.todoItems(completed: true)
        let pendingHomework = homeworkStore.pendingItems
        let completedHomework = homeworkStore.completedItems
        return LazyVStack(alignment: .leading, spacing: 12) {
            Picker("排序", selection: Binding(
                get: { model.todoSortMode },
                set: { mode in
                    if model.setTodoSortMode(mode) { listIssue = nil }
                    else { listIssue = model.storageIssue ?? "排序未保存，请重试。" }
                }
            )) {
                ForEach([PlannerTodoSortMode.date, .importance, .manual], id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.pickerStyle(.segmented)
            if let issue = model.storageIssue ?? listIssue ?? homeworkStore.storageIssue { Text(issue).foregroundStyle(.red) }
            if pending.isEmpty && completed.isEmpty && pendingHomework.isEmpty && completedHomework.isEmpty {
                Text("暂无待办或作业，点添加创建。").font(.subheadline).foregroundStyle(.secondary)
            }
            todoGroup("未完成", items: pending)
            if !pendingHomework.isEmpty {
                Text("未完成作业").font(.subheadline.weight(.semibold))
                ForEach(pendingHomework) { homeworkRow($0) }
            }
            if !completed.isEmpty || !completedHomework.isEmpty {
                DisclosureGroup(isExpanded: $completedExpanded) {
                    todoRows(completed)
                    if !completedHomework.isEmpty {
                        ForEach(completedHomework) { homeworkRow($0) }
                    }
                } label: {
                    Text("已完成").font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private func homeworkRow(_ item: LearningAssignment) -> some View {
        let overdue = !item.completed && item.dueAt.map { $0 <= .now } == true
        return HStack(spacing: 8) {
            Button {
                _ = homeworkStore.toggleCompleted(id: item.id)
                PocketHaptics.selection()
            } label: {
                Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
            }
            .accessibilityLabel("\(item.completed ? "标记未完成" : "标记完成")：\(item.title)")
            Button {
                homeworkEditor = LearningAssignmentEditorState(editing: item, defaultDay: selectedDay)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("作业")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                        Text(item.title)
                            .strikethrough(item.completed)
                            .foregroundStyle(item.completed ? .secondary : .primary)
                    }
                    Text(item.metaLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let deadline = item.deadlineLabel() {
                        Text(deadline)
                            .font(.caption)
                            .foregroundStyle(overdue ? Color.red : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                openURL(item.targetURL)
            } label: {
                Image(systemName: "arrow.up.right.square")
            }
            .accessibilityLabel(item.validatedSourceURL != nil ? "打开所填链接" : "打开\(item.platform.label)")
        }
        .accessibilityIdentifier("todo_homework_\(item.id)")
    }

    @ViewBuilder private func todoGroup(_ title: String, items: [PlannerItem]) -> some View {
        if !items.isEmpty {
            Text(title).font(.subheadline.weight(.semibold))
            todoRows(items)
        }
    }

    private func todoRows(_ items: [PlannerItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            HStack {
                row(item, showTodoDetails: true)
                if model.todoSortMode == .manual {
                    moveButton(item, neighbor: index > 0 ? items[index - 1] : nil, direction: .up)
                    moveButton(item, neighbor: index + 1 < items.count ? items[index + 1] : nil, direction: .down)
                }
            }
        }
    }

    private func moveButton(_ item: PlannerItem, neighbor: PlannerItem?, direction: PlannerTodoMove) -> some View {
        Button {
            guard let neighbor else { return }
            if !model.moveTodoItem(item.id, direction: direction, expectedNeighbor: neighbor.id) {
                listIssue = model.storageIssue ?? "待办顺序已变化，请重试。"
            } else { listIssue = nil }
        } label: {
            Image(systemName: direction == .up ? "arrow.up" : "arrow.down")
        }
        .disabled(neighbor == nil)
        .accessibilityLabel("\(direction == .up ? "上移" : "下移")\(item.title)")
    }

    private func row(_ item: PlannerItem, showTodoDetails: Bool = false) -> some View {
        HStack {
            Button {
                guard let current = model.toggleItem(item.id, expectedCompleted: item.isCompleted) else {
                    listIssue = model.storageIssue ?? "事项状态已变化，请重试。"
                    return
                }
                listIssue = nil
                Task {
                    guard await model.flushPendingWrites() else { return }
                    TaskReminders.refresh(items: model.allItems)
                    if item.isCompleted && !current.isCompleted,
                       model.allItems.first(where: { $0.id == current.id }) == current,
                       let reminder = TaskReminder.from(current, now: .now) {
                        let settled = Task { await TaskReminders.settledSchedule() }
                        model.trackReopenedReminder(id: current.id, reminder: reminder.time, update: settled)
                    }
                }
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
            }
            .accessibilityLabel("\(item.isCompleted ? "标记未完成" : "标记完成")\(item.title)")
            VStack(alignment: .leading) {
                Text(item.title).strikethrough(item.isCompleted)
                if showTodoDetails, let due = item.todo?.dueAt {
                    Text("截止 \(CampusClock.shortDate(CampusClock.day(due))) \(CampusClock.clockLabel(due))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if showTodoDetails, let importance = item.todo?.importance, importance != .normal {
                    Text(importance.title).font(.caption).foregroundStyle(.secondary)
                }
                if let time = item.scheduleLabel(on: selectedDay) {
                    Text(time).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let reminder = item.reminderAt, !item.isCompleted {
                Image(systemName: "bell")
                    .accessibilityLabel("提醒 \(CampusClock.shortDate(CampusClock.day(reminder))) \(CampusClock.clockLabel(reminder))")
            }
            Spacer()
            Button("编辑") { editor = PlannerEditorState(item: item, day: selectedDay) }
                .accessibilityLabel("编辑\(item.title)")
            Button(role: .destructive) {
                guard let deleted = model.deleteItemWithUndo(item.id) else { return }
                Task { if await model.flushPendingWrites() { TaskReminders.refresh(items: model.allItems) } }
                toastCenter.showUndo("已删除「\(deleted.item.title)」") {
                    if model.restoreDeletedItem(deleted) {
                        Task { if await model.flushPendingWrites() { TaskReminders.refresh(items: model.allItems) } }
                    }
                }
            } label: { Image(systemName: "trash") }
                .accessibilityLabel("删除\(item.title)")
        }
    }
}

@MainActor @Observable final class PlannerEditorState: Identifiable {
    struct ReminderRetry {
        let id: UUID
        let date: Date
    }

    let id = UUID()
    let item: PlannerItem?
    let day: String
    let newTodo: Bool
    var title: String {
        didSet {
            let next = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasTitle != next { hasTitle = next }
        }
    }
    private(set) var hasTitle: Bool
    var scheduled: Bool
    var date: Date
    var hasScheduleEnd: Bool
    var scheduleEndDate: Date
    var reminds: Bool
    var reminderDate: Date
    var writing = false
    var awaitingRetry = false
    var saving = false
    var reminderRequestID = UUID()
    var failure: String?
    var reminderRetry: ReminderRetry?
    var itemID: UUID?
    var baseline: PlannerItem?
    var hasDue: Bool
    var dueDate: Date
    var importance: PlannerImportance

    init(item: PlannerItem? = nil, day: String, newTodo: Bool = false) {
        self.item = item
        self.day = day
        self.newTodo = newTodo
        let initialTitle = item?.title ?? ""
        title = initialTitle
        hasTitle = !initialTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        scheduled = item?.scheduledAt != nil || (item == nil && !newTodo)
        let start = item?.scheduledAt ?? CampusClock.date(day) ?? .now
        date = start
        hasScheduleEnd = item?.scheduledEndAt != nil || (item == nil && !newTodo)
        scheduleEndDate = item?.scheduledEndAt ?? start.addingTimeInterval(3_600)
        reminds = item?.reminderAt != nil
        reminderDate = item?.reminderAt ?? .now.addingTimeInterval(600)
        itemID = item?.id
        baseline = item
        hasDue = item?.todo?.dueAt != nil
        dueDate = item?.todo?.dueAt ?? CampusClock.date(day) ?? .now
        importance = item?.todo?.importance ?? .normal
    }
}

struct PlannerEditor: View {
    let model: LocalPlanner
    @Bindable var state: PlannerEditorState
    @Environment(\.dismiss) private var dismiss

    init(model: LocalPlanner, state: PlannerEditorState) {
        self.model = model
        self.state = state
    }
    var body: some View {
        let controlsDisabled = state.saving || (state.awaitingRetry && !model.canEdit)
        NavigationStack {
            Form {
                Section {
                    PlannerTitleField(state: state, isDisabled: controlsDisabled)
                }
                Section {
                    Group {
                        Toggle("安排日期和时间", isOn: $state.scheduled)
                        if state.scheduled {
                            DatePicker("开始", selection: $state.date, displayedComponents: [.date, .hourAndMinute])
                            Toggle("设置结束时间", isOn: $state.hasScheduleEnd)
                                .onChange(of: state.hasScheduleEnd) { _, enabled in
                                    if enabled && state.scheduleEndDate <= state.date {
                                        state.scheduleEndDate = state.date.addingTimeInterval(3_600)
                                    }
                                }
                            if state.hasScheduleEnd {
                                DatePicker("结束", selection: $state.scheduleEndDate, displayedComponents: [.date, .hourAndMinute])
                            }
                            Text("日程使用上海时间，结束时间可以选在次日或更晚。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Toggle("设置截止时间", isOn: $state.hasDue)
                        if state.hasDue { DatePicker("截止", selection: $state.dueDate, displayedComponents: [.date, .hourAndMinute]) }
                        Picker("重要度", selection: $state.importance) {
                            ForEach([PlannerImportance.high, .normal, .low], id: \.self) { value in
                                Text(value.title).tag(value)
                            }
                        }
                        .pickerStyle(.segmented)
                        Toggle("一次性提醒", isOn: $state.reminds)
                        if state.reminds { DatePicker("提醒时间", selection: $state.reminderDate, displayedComponents: [.date, .hourAndMinute]) }
                    }.disabled(controlsDisabled)
                }
                if state.writing { ProgressView("正在保存事项") }
                else if state.saving { ProgressView("事项已保存，正在安排提醒") }
                if model.canRetrySave {
                    Button("重试保存本机数据") {
                        state.saving = true
                        state.writing = true
                        model.retrySave()
                        Task {
                            let saved = await model.flushPendingWrites()
                            state.saving = false
                            state.writing = false
                            guard saved else { return }
                            state.failure = nil
                            guard state.awaitingRetry, let id = state.itemID else {
                                TaskReminders.refresh(items: model.allItems)
                                return
                            }
                            state.awaitingRetry = false
                            let reminder = state.baseline?.reminderAt
                            finishSave(id: id, refreshReminders: true, ensureDelivery: state.reminderRetry?.id == id,
                                       active: state.baseline?.isCompleted == false,
                                       futureReminder: (reminder?.timeIntervalSinceNow ?? 0) > 0, savedReminder: reminder)
                        }
                    }
                }
                if let failure = state.failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(state.item == nil ? "添加日程或待办" : "编辑日程或待办")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        state.reminderRequestID = UUID()
                        dismiss()
                    }.disabled(state.writing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    PlannerSaveButton(model: model, state: state, action: save)
                }
            }
        }
        .interactiveDismissDisabled(state.writing)
        .onDisappear { state.reminderRequestID = UUID() }
    }
    private func save() {
        let current = state.itemID.flatMap { id in model.allItems.first { $0.id == id } }
        if state.itemID != nil && current == nil {
            state.failure = "事项已不存在，请关闭后重试。"
            return
        }
        var savedSchedule = state.scheduled ? state.date : nil
        var savedScheduleEnd = state.scheduled && state.hasScheduleEnd ? state.scheduleEndDate : nil
        let editedReminder = state.reminds ? state.reminderDate : nil
        let editedDue = state.hasDue ? state.dueDate : nil
        let savedTitle = state.baseline != nil && state.title == state.baseline?.title ? (current?.title ?? state.title) : state.title
        if let baseline = state.baseline {
            if savedSchedule == baseline.scheduledAt && savedScheduleEnd == baseline.scheduledEndAt {
                savedSchedule = current?.scheduledAt
                savedScheduleEnd = current?.scheduledEndAt
            } else if current?.scheduledAt != baseline.scheduledAt || current?.scheduledEndAt != baseline.scheduledEndAt {
                state.failure = "日程时间已在其他窗口更改，请重新打开后编辑。"
                return
            }
        }
        if let start = savedSchedule, let end = savedScheduleEnd, end <= start {
            state.failure = "结束时间必须晚于开始时间。"
            return
        }
        let savedReminder = state.baseline != nil && editedReminder == state.baseline?.reminderAt ? current?.reminderAt : editedReminder
        let baselineDue = state.baseline?.todo?.dueAt
        let baselineImportance = state.baseline?.todo?.importance ?? .normal
        let due = state.baseline != nil && editedDue == baselineDue ? current?.todo?.dueAt : editedDue
        let priority = state.baseline != nil && state.importance == baselineImportance ? (current?.todo?.importance ?? .normal) : state.importance
        let details: PlannerTodoDetails? = (state.newTodo || current?.todo != nil || due != nil || priority != .normal)
            ? PlannerTodoDetails(dueAt: due, importance: priority) : nil
        let active = current?.isCompleted != true
        let isRetry = active && state.itemID == state.reminderRetry?.id && savedReminder != nil
            && savedReminder == state.reminderRetry?.date && savedReminder == current?.reminderAt
        let reminderChanged = savedReminder != current?.reminderAt
        let titleChanged = current.map { savedTitle.trimmingCharacters(in: .whitespacesAndNewlines) != $0.title } ?? false
        let futureReminder = savedReminder.map { $0.timeIntervalSinceNow > 0 } ?? false
        let refreshReminders = reminderChanged || isRetry || (active && futureReminder && titleChanged)
        let ensureDelivery = active && savedReminder != nil && (reminderChanged || isRetry)
        if ensureDelivery, let savedReminder, floor(savedReminder.timeIntervalSince1970) <= Date.now.timeIntervalSince1970 {
            state.failure = "请选择未来的提醒时间。"
            return
        }
        guard let id = model.saveItem(id: state.itemID, title: savedTitle, scheduledAt: savedSchedule,
                                      scheduledEndAt: savedScheduleEnd, reminderAt: savedReminder, todo: details) else {
            state.failure = model.storageIssue ?? "更改未保存，请重试。"
            return
        }
        state.itemID = id
        state.baseline = model.allItems.first { $0.id == id }
        if let saved = state.baseline {
            state.title = saved.title
            state.scheduled = saved.scheduledAt != nil
            if let value = saved.scheduledAt { state.date = value }
            state.hasScheduleEnd = saved.scheduledEndAt != nil
            state.scheduleEndDate = saved.scheduledEndAt ?? state.date.addingTimeInterval(3_600)
            state.reminds = saved.reminderAt != nil
            if let value = saved.reminderAt { state.reminderDate = value }
            state.hasDue = saved.todo?.dueAt != nil
            if let value = saved.todo?.dueAt { state.dueDate = value }
            state.importance = saved.todo?.importance ?? .normal
        }
        state.saving = true
        state.writing = true
        state.awaitingRetry = false
        Task {
            let saved = await model.flushPendingWrites()
            state.writing = false
            state.saving = false
            guard saved else {
                state.awaitingRetry = true
                if ensureDelivery, let savedReminder {
                    state.reminderRetry = .init(id: id, date: savedReminder)
                }
                state.failure = model.storageIssue ?? "更改未保存，请重试。"
                return
            }
            finishSave(id: id, refreshReminders: refreshReminders, ensureDelivery: ensureDelivery,
                       active: active, futureReminder: futureReminder, savedReminder: savedReminder)
        }
    }

    private func finishSave(id: UUID, refreshReminders: Bool, ensureDelivery: Bool,
                            active: Bool, futureReminder: Bool, savedReminder: Date?) {
        guard refreshReminders else { dismiss(); return }
        TaskReminders.refresh(items: model.allItems, requestPermission: ensureDelivery, preferredID: ensureDelivery ? id : nil)
        if active, futureReminder, let attemptedReminder = savedReminder {
            state.saving = ensureDelivery
            let requestID = UUID()
            let attempt = model.beginReminderAttempt(for: id)
            state.reminderRequestID = requestID
            if !ensureDelivery {
                // Title-only refresh does not wait in the editor or request permission.
                state.reminderRequestID = UUID()
                dismiss()
            }
            Task {
                let scheduledResult = await TaskReminders.settledSchedule()
                let currentAttempt = model.finishReminderAttempt(for: id, attempt: attempt)
                if state.reminderRequestID != requestID {
                    if currentAttempt {
                        model.updateReminderFeedback(id: id, reminder: attemptedReminder, scheduled: scheduledResult)
                    }
                    return
                }
                state.saving = false
                guard currentAttempt, state.itemID == id, let latest = model.allItems.first(where: { $0.id == id }),
                      !latest.isCompleted, latest.reminderAt == attemptedReminder else {
                    state.reminderRetry = nil
                    state.failure = "事项或提醒已更改，请重新检查。"
                    return
                }
                if scheduledResult.contains(id) {
                    model.dismissReminderFailure(id)
                    state.reminderRetry = nil
                    dismiss()
                } else {
                    state.reminderRetry = PlannerEditorState.ReminderRetry(id: id, date: attemptedReminder)
                    state.failure = "待办已保存，提醒未安排。请检查通知权限、提醒时间及已安排提醒的数量后再试。"
                }
            }
        } else { dismiss() }
    }
}

struct PlannerTitleInput: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let isDisabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField(frame: .zero)
        field.placeholder = placeholder
        field.accessibilityLabel = placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .never
        field.returnKeyType = .done
        field.isEnabled = !isDisabled
        field.textColor = isDisabled ? .secondaryLabel : .label
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.text = text
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if uiView.markedTextRange == nil, uiView.text != text {
            uiView.text = text
        }
        if uiView.isEnabled == isDisabled {
            uiView.isEnabled = !isDisabled
            uiView.textColor = isDisabled ? .secondaryLabel : .label
        }
    }

    static func resolvedSize(proposal: ProposedViewSize, intrinsic: CGSize) -> CGSize? {
        let fallbackWidth = intrinsic.width.isFinite && intrinsic.width >= 0 ? intrinsic.width : 0
        let intrinsicHeight = intrinsic.height.isFinite && intrinsic.height > 0 ? intrinsic.height : 22
        let height = max(intrinsicHeight, 22)
        guard let proposedWidth = proposal.width else {
            return CGSize(width: fallbackWidth, height: height)
        }
        guard proposedWidth.isFinite else {
            return nil
        }
        return CGSize(width: max(0, proposedWidth), height: height)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        Self.resolvedSize(proposal: proposal, intrinsic: uiView.intrinsicContentSize)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PlannerTitleInput

        init(_ parent: PlannerTitleInput) {
            self.parent = parent
        }

        @objc func textChanged(_ sender: UITextField) {
            let next = sender.text ?? ""
            if parent.text != next {
                parent.text = next
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            let next = textField.text ?? ""
            if parent.text != next {
                parent.text = next
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}

private struct PlannerTitleField: View {
    @Bindable var state: PlannerEditorState
    let isDisabled: Bool

    var body: some View {
        PlannerTitleInput(text: $state.title, placeholder: "标题", isDisabled: isDisabled)
    }
}

private struct PlannerSaveButton: View {
    let model: LocalPlanner
    let state: PlannerEditorState
    let action: () -> Void

    var body: some View {
        Button("保存", action: action)
            .disabled(state.saving || !state.hasTitle || !model.canEdit)
    }
}

struct ReminderReopenFeedback: View {
    let model: LocalPlanner

    var body: some View {
        if model.canRetrySave {
            Button("本机更改尚未保存，重试保存") {
                model.retrySave()
                Task {
                    guard await model.flushPendingWrites() else { return }
                    model.reconcile()
                    if await model.flushPendingWrites() { TaskReminders.refresh(items: model.allItems) }
                }
            }
            .padding(12)
            .modifier(PocketSurface(shape: PocketStyle.continuous(PocketStyle.Radius.control)))
        } else if model.hasSavedAgenda, let failure = model.reminderFailures.first {
            VStack(alignment: .leading, spacing: 8) {
                Text("上次未能安排「\(failure.title)」的提醒。请检查通知权限、提醒时间及已安排提醒的数量。")
                    .font(.subheadline)
                HStack {
                    if model.reminderRetryTime(for: failure.id) != nil {
                        Button("重试") {
                            guard let reminder = model.reminderRetryTime(for: failure.id) else { return }
                            TaskReminders.refresh(items: model.allItems, requestPermission: true, preferredID: failure.id)
                            let settled = Task { await TaskReminders.settledSchedule() }
                            model.trackReopenedReminder(id: failure.id, reminder: reminder, update: settled)
                        }
                    }
                    Spacer(minLength: 0)
                    Button("知道了") { model.dismissReminderFailure(failure.id) }
                }
            }
            .padding(12)
            .modifier(PocketSurface(shape: PocketStyle.continuous(PocketStyle.Radius.control)))
            .accessibilityElement(children: .contain)
        }
    }
}
