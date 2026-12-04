import SwiftUI

struct PlannerAgenda: View {
    let model: LocalPlanner
    let day: String
    @State private var editor: PlannerEditorState?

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
        .sheet(item: $editor) { state in
            PlannerEditor(model: model, state: state)
                .environment(\.calendar, CampusClock.calendar)
                .environment(\.timeZone, CampusClock.timeZone)
        }
    }

    private func row(_ item: PlannerItem) -> some View {
        HStack {
            Button {
                model.toggleItem(item.id)
                guard model.storageIssue == nil else { return }
                let update = TaskReminders.refresh(items: model.allItems)
                if item.isCompleted, let reminder = item.reminderAt,
                   let current = model.allItems.first(where: { $0.id == item.id }),
                   TaskReminder.from(current, now: .now) != nil {
                    model.trackReopenedReminder(id: item.id, reminder: reminder, update: update)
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
                model.deleteItem(item.id)
                if model.storageIssue == nil { TaskReminders.refresh(items: model.allItems) }
            } label: { Image(systemName: "trash") }
                .accessibilityLabel("删除\(item.title)")
        }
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
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var scheduled: Bool
    @State private var date: Date
    @State private var reminds: Bool
    @State private var reminderDate: Date
    @State private var saving = false
    @State private var failure: String?
    @State private var itemID: UUID?

    init(model: LocalPlanner, state: PlannerEditorState) {
        self.model = model
        self.state = state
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
        guard let id = model.saveItem(id: itemID, title: title, scheduledAt: scheduled ? date : nil, reminderAt: reminder) else {
            failure = model.storageIssue ?? "更改未保存，请重试。"
            return
        }
        itemID = id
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

struct ReminderReopenFeedback: View {
    let model: LocalPlanner

    var body: some View {
        if let failure = model.reminderFailures.first {
            HStack(alignment: .top, spacing: 12) {
                Text("恢复「\(failure.title)」时提醒未安排。请检查通知权限、提醒时间及已安排提醒的数量。")
                    .font(.subheadline)
                Spacer(minLength: 0)
                Button("知道了") { model.dismissReminderFailure(failure.id) }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
        }
    }
}
