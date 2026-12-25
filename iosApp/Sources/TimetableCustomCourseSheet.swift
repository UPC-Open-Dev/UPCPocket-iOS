import SwiftUI

struct TimetableCustomCourseSheet: View {
    private static let periodPresets: [(Int, Int)] = [(1, 2), (3, 4), (5, 6), (7, 8), (9, 10), (11, 12)]

    let editing: CustomTimetableCourse?
    let availableTerms: [SchoolTerm]
    let initialTerm: SchoolTerm?
    let initialWeek: Int?
    let bellTime: (Int) -> BellTime?
    let onSave: (CustomTimetableCourseDraft) -> Void
    var onDelete: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appearance) private var appearance

    @State private var courseName: String
    @State private var selectedTermID: TermID
    @State private var weekday: Int
    @State private var startPeriod: Int
    @State private var endPeriod: Int
    @State private var selectedWeeks: Set<Int>
    @State private var teacher: String
    @State private var location: String
    @State private var note: String
    @State private var nameError: String?
    @State private var weeksError: String?
    @State private var confirmDelete = false

    private let terms: [SchoolTerm]

    init(
        editing: CustomTimetableCourse?,
        availableTerms: [SchoolTerm],
        initialTerm: SchoolTerm?,
        initialWeek: Int?,
        bellTime: @escaping (Int) -> BellTime?,
        onSave: @escaping (CustomTimetableCourseDraft) -> Void,
        onDelete: ((String) -> Void)? = nil
    ) {
        let resolvedTerms = availableTerms.isEmpty ? BuiltInTimetableTerms.defaultTerms : availableTerms
        let defaultTerm: SchoolTerm = {
            if let editing, let match = resolvedTerms.first(where: { $0.id == editing.termID }) {
                return match
            }
            if let initialTerm, let match = resolvedTerms.first(where: { $0.id == initialTerm.id }) {
                return match
            }
            return resolvedTerms[0]
        }()
        let clampedTotal = max(1, defaultTerm.totalWeeks)
        let defaultWeeks: Set<Int> = {
            if let editing {
                let filtered = Set(editing.weeks.filter { (1...clampedTotal).contains($0) })
                return filtered.isEmpty ? Set(1...clampedTotal) : filtered
            }
            return Set(1...clampedTotal)
        }()

        self.editing = editing
        self.availableTerms = availableTerms
        self.initialTerm = initialTerm
        self.initialWeek = initialWeek
        self.bellTime = bellTime
        self.onSave = onSave
        self.onDelete = onDelete
        self.terms = resolvedTerms

        _courseName = State(initialValue: editing?.courseName ?? "")
        _selectedTermID = State(initialValue: defaultTerm.id)
        _weekday = State(initialValue: editing?.weekday ?? 1)
        _startPeriod = State(initialValue: min(max(editing?.startPeriod ?? 1, 1), 12))
        _endPeriod = State(initialValue: min(max(editing?.endPeriod ?? 2, editing?.startPeriod ?? 1), 12))
        _selectedWeeks = State(initialValue: defaultWeeks)
        _teacher = State(initialValue: editing?.teacher ?? "")
        _location = State(initialValue: editing?.location ?? "")
        _note = State(initialValue: editing?.note ?? "")
    }

    private var selectedTerm: SchoolTerm {
        terms.first { $0.id == selectedTermID } ?? terms[0]
    }

    private var bellPreview: String {
        if let start = bellTime(startPeriod), let end = bellTime(endPeriod) {
            return "\(start.startsAt)–\(end.endsAt)"
        }
        return "时间待确认"
    }

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 640) {
                VStack(alignment: .leading, spacing: 14) {
                    noteBanner
                    basicInfoCard
                    scheduleCard
                    weeksCard
                    optionalDetailsCard
                    if let editing, onDelete != nil {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("删除自建课程", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .pocketSecondaryButton(tint: .red)
                        .accessibilityIdentifier("custom_course_delete_button")
                    }
                }
            }
            .navigationTitle(editing == nil ? "添加自定义课程" : "编辑自定义课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { submit() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("custom_course_save_button")
                }
            }
            .alert("删除自建课程？", isPresented: $confirmDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    guard let editing else { return }
                    onDelete?(editing.id)
                    dismiss()
                }
            } message: {
                if let editing {
                    Text("将从本机课表、首页和桌面组件移除「\(editing.courseName)」，不影响学校官方课程。")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var noteBanner: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("本机保留")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(appearance.resolvedAccentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(appearance.resolvedAccentColor)
                    Spacer()
                }
                Text("仅保存于本机，不影响学校官方课表，换号或未同步也能查看。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var basicInfoCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("课程名称 *")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("例如：高等数学答疑", text: $courseName)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: courseName) { _, newValue in
                            if newValue.count > 60 { courseName = String(newValue.prefix(60)) }
                            nameError = nil
                        }
                        .accessibilityIdentifier("custom_course_name_input")
                    if let nameError {
                        Text(nameError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                Divider()
                HStack {
                    Text("所属学期")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("所属学期", selection: $selectedTermID) {
                        ForEach(terms) { term in
                            Text("\(term.label)（\(term.totalWeeks) 周）").tag(term.id)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: selectedTermID) { _, newID in
                        guard let term = terms.first(where: { $0.id == newID }) else { return }
                        let all = Set(1...max(1, term.totalWeeks))
                        let clamped = selectedWeeks.intersection(all)
                        selectedWeeks = clamped.isEmpty ? all : clamped
                        weeksError = nil
                    }
                }
            }
        }
    }

    private var scheduleCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("上课星期")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { iso in
                                PocketChip(
                                    title: CampusClock.isoWeekdayLabel(iso),
                                    selected: weekday == iso,
                                    horizontalPadding: 12
                                ) {
                                    weekday = iso
                                }
                            }
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("上课节次")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(bellPreview)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(appearance.resolvedAccentColor)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.periodPresets, id: \.0) { preset in
                                PocketChip(
                                    title: "\(preset.0)–\(preset.1)",
                                    selected: startPeriod == preset.0 && endPeriod == preset.1,
                                    horizontalPadding: 12
                                ) {
                                    startPeriod = preset.0
                                    endPeriod = preset.1
                                }
                            }
                        }
                    }
                    HStack(spacing: 12) {
                        Picker("起始节次", selection: $startPeriod) {
                            ForEach(WeekLayout.periods, id: \.self) { period in
                                Text("第 \(period) 节起").tag(period)
                            }
                        }
                        .onChange(of: startPeriod) { _, newStart in
                            if endPeriod < newStart { endPeriod = newStart }
                        }
                        Text("至")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Picker("结束节次", selection: $endPeriod) {
                            ForEach(startPeriod...WeekLayout.periods.upperBound, id: \.self) { period in
                                Text("第 \(period) 节止").tag(period)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var weeksCard: some View {
        let total = max(1, selectedTerm.totalWeeks)
        let allWeeks = Set(1...total)
        let oddWeeks = allWeeks.filter { $0 % 2 == 1 }
        let evenWeeks = allWeeks.filter { $0 % 2 == 0 }
        let weeksLabel = formatCustomWeeksLabel(Array(selectedWeeks))
        return PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("上课周次 *")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(weeksLabel.isEmpty ? "未选择" : "第 \(weeksLabel) 周")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(weeksError != nil ? Color.red : appearance.resolvedAccentColor)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        PocketChip(title: "全学期", selected: selectedWeeks == allWeeks, horizontalPadding: 12) {
                            selectedWeeks = allWeeks
                            weeksError = nil
                        }
                        PocketChip(title: "单周", selected: !oddWeeks.isEmpty && selectedWeeks == oddWeeks, horizontalPadding: 12) {
                            selectedWeeks = oddWeeks
                            weeksError = nil
                        }
                        PocketChip(title: "双周", selected: !evenWeeks.isEmpty && selectedWeeks == evenWeeks, horizontalPadding: 12) {
                            selectedWeeks = evenWeeks
                            weeksError = nil
                        }
                        if let initialWeek, allWeeks.contains(initialWeek) {
                            PocketChip(title: "仅第 \(initialWeek) 周", selected: selectedWeeks == [initialWeek], horizontalPadding: 12) {
                                selectedWeeks = [initialWeek]
                                weeksError = nil
                            }
                        }
                    }
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 46, maximum: 64), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(1...total, id: \.self) { week in
                        let active = selectedWeeks.contains(week)
                        Button {
                            if active { selectedWeeks.remove(week) } else { selectedWeeks.insert(week) }
                            weeksError = nil
                        } label: {
                            Text("\(week)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(active ? Color.white : Color.primary)
                                .background(
                                    active ? appearance.resolvedSelectionColor : Color.primary.opacity(0.06),
                                    in: PocketStyle.continuous(PocketStyle.Radius.nested)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(week) 周")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                if let weeksError {
                    Text(weeksError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var optionalDetailsCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("教师（选填）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("任课教师", text: $teacher)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: teacher) { _, newValue in
                            if newValue.count > 40 { teacher = String(newValue.prefix(40)) }
                        }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("地点（选填）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("例如：南教 105", text: $location)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: location) { _, newValue in
                            if newValue.count > 60 { location = String(newValue.prefix(60)) }
                        }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("备注（选填）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("补充说明或提醒", text: $note)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: note) { _, newValue in
                            if newValue.count > 120 { note = String(newValue.prefix(120)) }
                        }
                }
            }
        }
    }

    private func submit() {
        let trimmedName = courseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            nameError = "请填写课程名称"
            return
        }
        if selectedWeeks.isEmpty {
            weeksError = "请至少选择一周"
            return
        }
        let draft = CustomTimetableCourseDraft(
            termYear: selectedTerm.id.year,
            term: selectedTerm.id.term,
            courseName: trimmedName,
            weekday: weekday,
            startPeriod: startPeriod,
            endPeriod: endPeriod,
            weeks: Array(selectedWeeks).sorted(),
            teacher: teacher,
            location: location,
            note: note
        )
        guard let normalized = draft.normalized() else {
            nameError = "请检查课程信息"
            return
        }
        onSave(normalized)
        dismiss()
    }
}

struct TimetableConflictBanner: View {
    let conflicts: [TimetableCourseConflict]
    let onDeleteCourse: (String) -> Void
    let onRemoveWeek: (String, Int) -> Void
    let onKeepBoth: (String, String) -> Void

    @State private var expanded = false

    var body: some View {
        let shown = expanded ? conflicts : Array(conflicts.prefix(2))
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("检测到 \(conflicts.count) 处自建课程冲突")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, conflict in
                    let isDuplicate = conflict.kind == .duplicate
                    let periodText = conflict.startPeriod == conflict.endPeriod
                        ? "第\(conflict.startPeriod)节"
                        : "第\(conflict.startPeriod)–\(conflict.endPeriod)节"
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(isDuplicate ? "疑似重复" : "时间重叠")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((isDuplicate ? Color.red : Color.orange).opacity(0.14), in: Capsule())
                                .foregroundStyle(isDuplicate ? .red : .orange)
                            Text("第 \(conflict.week) 周 · \(CampusClock.isoWeekdayLabel(conflict.weekday)) \(periodText)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(
                            isDuplicate
                                ? "自建「\(conflict.customCourseName)」与官方课「\(conflict.officialCourseName)」同名且时段重叠。"
                                : "自建「\(conflict.customCourseName)」与官方课「\(conflict.officialCourseName)」时段重叠，网格将并排显示。"
                        )
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                Button("删除自建课", role: .destructive) {
                                    onDeleteCourse(conflict.customCourseId)
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.red)
                                Button("仅移除第 \(conflict.week) 周") {
                                    onRemoveWeek(conflict.customCourseId, conflict.week)
                                }
                                .font(.footnote.weight(.medium))
                                Button("保留两者") {
                                    onKeepBoth(conflict.customCourseId, conflict.signature)
                                }
                                .font(.footnote.weight(.medium))
                            }
                        }
                    }
                    if index < shown.count - 1 {
                        Divider()
                    }
                }
                if conflicts.count > 2 {
                    Button(expanded ? "收起" : "展开全部 \(conflicts.count) 条冲突") {
                        expanded.toggle()
                    }
                    .font(.footnote.weight(.medium))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
