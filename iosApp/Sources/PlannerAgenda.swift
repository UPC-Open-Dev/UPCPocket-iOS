import SwiftUI

struct PlannerAgenda: View {
    let model: LocalPlanner
    let day: String
    @State private var editor: PlannerEditorState?
    @State private var reminderAttempts: [UUID: UUID] = [:]
    @State private var reminderFailure: (id: UUID, title: String)?

    var body: some View {
        let scheduled = model.items(on: day)
        let overdue = day == CampusClock.day(.now) ? model.overdueItems(before: day) : []
        let unscheduled = model.unscheduledItems
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("个人日程与待办").font(.headline)
                Spacer()
                Button { editor = PlannerEditorState(day: day) } label: { Label("添加", systemImage: "plus") }
            }
            if let issue = model.storageIssue {
                Text(issue).foregroundStyle(.red)
            }
            if scheduled.isEmpty && overdue.isEmpty && unscheduled.isEmpty {
                Text("暂无日程或待办，点添加创建。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !scheduled.isEmpty {
                Text("当天").font(.subheadline.weight(.semibold))
                ForEach(scheduled) { row($0) }
            }
            if !overdue.isEmpty {
                Text("往日未完成").font(.subheadline.weight(.semibold))
                ForEach(overdue) { row($0) }
            }
            if !unscheduled.isEmpty {
                Text("未排期").font(.subheadline.weight(.semibold))
                ForEach(unscheduled) { row($0) }
            }
        }
        .alert("提醒未安排", isPresented: Binding(
            get: { reminderFailure != nil },
            set: { if !$0 { reminderFailure = nil } }
        )) {
            Button("好", role: .cancel) { reminderFailure = nil }
        } message: {
            Text("\(reminderFailure?.title ?? "待办")已保存，提醒未安排。请检查通知权限、提醒时间及已安排提醒的数量后再试。")
        }
        .sheet(item: $editor) { state in
            PlannerEditor(model: model, state: state) { id in
                reminderAttempts[id] = nil
                if reminderFailure?.id == id { reminderFailure = nil }
            }
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        }
    }

    private func row(_ item: PlannerItem) -> some View {
        HStack {
            Button {
                reminderAttempts[item.id] = nil
                if reminderFailure?.id == item.id { reminderFailure = nil }
                model.toggleItem(item.id)
                guard model.storageIssue == nil else { return }
                let update = TaskReminders.refresh(items: model.allItems)
                if item.isCompleted, let reminder = item.reminderAt,
                   TaskReminder.from(model.allItems.first { $0.id == item.id } ?? item, now: .now) != nil {
                    let attempt = UUID()
                    reminderAttempts[item.id] = attempt
                    Task {
                        let scheduled = await update.value
                        guard reminderAttempts[item.id] == attempt else { return }
                        reminderAttempts[item.id] = nil
                        let current = model.allItems.first { $0.id == item.id }
                        if ReminderReopenResult.shouldShowFailure(item: current, id: item.id,
                                                                  reminder: reminder, scheduled: scheduled) {
                            reminderFailure = (item.id, current?.title ?? item.title)
                        }
                    }
                }
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
            }
            .accessibilityLabel(item.isCompleted ? "标记未完成" : "标记完成")
            VStack(alignment: .leading) {
                Text(item.title).strikethrough(item.isCompleted)
                if let date = item.scheduledAt {
                    let dateLabel = CampusClock.day(date) == day ? "" : CampusClock.shortDate(CampusClock.day(date)) + " "
                    Text(dateLabel + CampusClock.clockLabel(date)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let reminder = item.reminderAt, !item.isCompleted {
                Image(systemName: "bell")
                    .accessibilityLabel("提醒 \(CampusClock.shortDate(CampusClock.day(reminder))) \(CampusClock.clockLabel(reminder))")
            }
            Spacer()
            Button("编辑") { editor = PlannerEditorState(item: item, day: day) }
            Button(role: .destructive) {
                reminderAttempts[item.id] = nil
                if reminderFailure?.id == item.id { reminderFailure = nil }
                model.deleteItem(item.id)
                if model.storageIssue == nil { TaskReminders.refresh(items: model.allItems) }
            } label: { Image(systemName: "trash") }
                .accessibilityLabel("删除\(item.title)")
        }
    }
}

enum ReminderReopenResult {
    static func shouldShowFailure(item: PlannerItem?, id: UUID, reminder: Date, scheduled: Set<UUID>) -> Bool {
        guard let item, item.id == id, !item.isCompleted, item.reminderAt == reminder else { return false }
        return !scheduled.contains(id)
    }
}

private struct PlannerEditorState: Identifiable {
    let id = UUID()
    var item: PlannerItem?
    var day: String
}

private struct PlannerEditor: View {
    let model: LocalPlanner
    let state: PlannerEditorState
    let reminderChanged: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var scheduled: Bool
    @State private var date: Date
    @State private var reminds: Bool
    @State private var reminderDate: Date
    @State private var saving = false
    @State private var failure: String?
    @State private var itemID: UUID?

    init(model: LocalPlanner, state: PlannerEditorState, reminderChanged: @escaping (UUID) -> Void) {
        self.model = model
        self.state = state
        self.reminderChanged = reminderChanged
        _title = State(initialValue: state.item?.title ?? "")
        _scheduled = State(initialValue: state.item?.scheduledAt != nil || state.item == nil)
        _date = State(initialValue: state.item?.scheduledAt ?? CampusClock.date(state.day) ?? .now)
        _reminds = State(initialValue: state.item?.reminderAt != nil)
        _reminderDate = State(initialValue: state.item?.reminderAt ?? .now.addingTimeInterval(600))
        _itemID = State(initialValue: state.item?.id)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $title)
                Toggle("安排日期和时间", isOn: $scheduled)
                if scheduled { DatePicker("时间", selection: $date, displayedComponents: [.date, .hourAndMinute]) }
                Toggle("一次性提醒", isOn: $reminds)
                if reminds { DatePicker("提醒时间", selection: $reminderDate, displayedComponents: [.date, .hourAndMinute]) }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(state.item == nil ? "添加日程或待办" : "编辑日程或待办")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.storageIssue != nil)
                }
            }
        }
    }
    private func save() {
        let reminder = reminds ? reminderDate : nil
        let ensureDelivery = reminder != nil && state.item?.isCompleted != true
            && (reminder != state.item?.reminderAt || failure != nil)
        if ensureDelivery, let reminder, floor(reminder.timeIntervalSince1970) <= Date.now.timeIntervalSince1970 {
            failure = "请选择未来的提醒时间。"
            return
        }
        let previousReminder = model.allItems.first { $0.id == itemID }?.reminderAt
        guard let id = model.saveItem(id: itemID, title: title, scheduledAt: scheduled ? date : nil, reminderAt: reminder) else {
            failure = model.storageIssue ?? "更改未保存，请重试。"
            return
        }
        itemID = id
        if reminder != previousReminder { reminderChanged(id) }
        let update = TaskReminders.refresh(items: model.allItems, requestPermission: ensureDelivery, preferredID: ensureDelivery ? id : nil)
        if ensureDelivery {
            saving = true
            Task {
                let scheduled = await update.value
                saving = false
                if scheduled.contains(id) { dismiss() }
                else { failure = "待办已保存，提醒未安排。请检查通知权限、提醒时间及已安排提醒的数量后再试。" }
            }
        } else { dismiss() }
    }
}
