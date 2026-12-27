import SwiftUI

struct LearningAssignmentEditorState: Identifiable {
    let id = UUID()
    let editing: LearningAssignment?
    let defaultDay: String
}

struct LearningAssignmentEditorSheet: View {
    let store: LearningAssignmentStore
    let state: LearningAssignmentEditorState
    var courseSuggestions: [String] = []
    var onSaved: ((LearningAssignment) -> Void)? = nil
    var onDeleted: ((LearningAssignmentStore.DeletedAssignment) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var platform: LearningAssignmentPlatform
    @State private var title: String
    @State private var course: String
    @State private var hasDue: Bool
    @State private var dueDate: Date
    @State private var sourceUrl: String
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    init(
        store: LearningAssignmentStore,
        state: LearningAssignmentEditorState,
        courseSuggestions: [String] = [],
        onSaved: ((LearningAssignment) -> Void)? = nil,
        onDeleted: ((LearningAssignmentStore.DeletedAssignment) -> Void)? = nil
    ) {
        self.store = store
        self.state = state
        self.courseSuggestions = Array(Set(courseSuggestions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        self.onSaved = onSaved
        self.onDeleted = onDeleted

        let existing = state.editing
        _platform = State(initialValue: existing?.platform ?? .ketangpai)
        _title = State(initialValue: existing?.title ?? "")
        _course = State(initialValue: existing?.course ?? "")
        _hasDue = State(initialValue: existing?.dueAt != nil || existing == nil)
        let defaultDate = CampusClock.date(state.defaultDay)?.addingTimeInterval(20 * 3600) ?? .now
        _dueDate = State(initialValue: existing?.dueAt ?? defaultDate)
        _sourceUrl = State(initialValue: existing?.sourceUrl ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("平台") {
                    Picker("学习平台", selection: $platform) {
                        ForEach(LearningAssignmentPlatform.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("作业信息") {
                    TextField("作业标题（必填）", text: $title)
                        .accessibilityIdentifier("homework_title_input")
                    TextField("所属课程（必填）", text: $course)
                        .accessibilityIdentifier("homework_course_input")
                    if !courseSuggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(courseSuggestions.prefix(12), id: \.self) { name in
                                    Button(name) { course = name }
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("截止时间") {
                    Toggle("设置截止时间", isOn: $hasDue)
                    if hasDue {
                        DatePicker("截止", selection: $dueDate, displayedComponents: [.date, .hourAndMinute])
                    }
                }

                Section {
                    TextField("作业链接（选填，HTTPS 官方域名）", text: $sourceUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("直达链接")
                } footer: {
                    Text("独立保存在本机，不受学校账号切换影响。留空则默认打开「\(platform.label)」首页。")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if let editing = state.editing {
                    Section {
                        Button("删除这条作业", role: .destructive) {
                            confirmDelete = true
                        }
                        .accessibilityIdentifier("homework_delete_button")
                        Text("已标记：\(editing.completed ? "已完成" : "未完成")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(state.editing == nil ? "新增作业" : "编辑作业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { submit() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("homework_save_button")
                }
            }
            .alert("删除这条作业？", isPresented: $confirmDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    guard let editing = state.editing,
                          let deleted = store.deleteWithUndo(id: editing.id) else { return }
                    onDeleted?(deleted)
                    dismiss()
                }
            } message: {
                if let editing = state.editing {
                    Text("将移除「\(editing.title)」。")
                }
            }
        }
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
    }

    private func submit() {
        switch store.save(
            editingID: state.editing?.id,
            platform: platform,
            title: title,
            course: course,
            dueAt: hasDue ? dueDate : nil,
            sourceUrlRaw: sourceUrl
        ) {
        case .success(let item):
            PocketHaptics.success()
            onSaved?(item)
            dismiss()
        case .failure(let err):
            errorMessage = err.message
        }
    }
}
