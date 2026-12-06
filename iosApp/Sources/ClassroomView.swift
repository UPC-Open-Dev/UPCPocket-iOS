import SwiftUI

struct ClassroomView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    let model: ClassroomModel

    @State private var onlyAvailable = false
    @State private var wingFilter: ZhuoyueWingFilter = .all
    @State private var showDatePicker = false
    @State private var draftDate: Date = .now
    @State private var showFilterSheet = false
    @State private var selectedRoomDetail: RoomDetailSelection?

    var body: some View {
        let matchingResult = model.matchingResult
        let displayResult = matchingResult.map {
            ClassroomPresentation.filterZhuoyueWing($0, campus: model.filters.campus, filter: wingFilter)
        }
        let campusBuildings = model.buildings.isEmpty ? [ClassroomFilters.allBuildings] : model.buildings

        PageScroll(maxWidth: 960) {
            VStack(alignment: .leading, spacing: 14) {
                filterPanel
                queryActionsCard(hasCurrentResult: matchingResult != nil)

                if let displayResult {
                    resultSummaryCard(displayResult)
                    resultGroupsSection(displayResult, rawHasRooms: !(matchingResult?.rooms.isEmpty ?? true))
                } else if !model.isLoading && model.lastError == nil {
                    PocketCard {
                        Text(promptText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("空闲教室")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
        .task {
            await model.prepareForVisit()
        }
        .onChange(of: model.filters.campus) { _, _ in
            wingFilter = .all
            selectedRoomDetail = nil
        }
        .sheet(isPresented: $showDatePicker) {
            datePickerSheet
        }
        .sheet(isPresented: $showFilterSheet) {
            ClassroomFilterSheet(
                campus: model.filters.campus,
                buildings: campusBuildings,
                initialBuilding: model.filters.building,
                initialPeriods: model.filters.periods,
                initialWingFilter: wingFilter,
                isLoading: model.isLoading,
                hasCampusResult: model.latestResult?.query?.campus == model.filters.campus,
                onApply: { building, periods, wing, explicitlySelected in
                    model.applyDetailedFilters(
                        building: building,
                        periods: periods,
                        customPeriodsExplicitlySelected: explicitlySelected
                    )
                    wingFilter = wing
                    showFilterSheet = false
                },
                onQueryAll: { periods, wing, explicitlySelected in
                    model.applyDetailedFilters(
                        building: ClassroomFilters.allBuildings,
                        periods: periods,
                        customPeriodsExplicitlySelected: explicitlySelected
                    )
                    wingFilter = wing
                    showFilterSheet = false
                    Task { await model.query() }
                }
            )
        }
        .sheet(item: $selectedRoomDetail) { selection in
            ClassroomRoomDetailSheet(selection: selection)
        }
    }

    private var promptText: String {
        if model.filters.periods.isEmpty { return "至少选择一节。" }
        if model.latestResult != nil { return "条件已更改，请查询。" }
        return "等待查询。"
    }

    private var filterPanel: some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("校区")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(CampusChoice.allCases) { campus in
                        PocketChip(
                            title: campus.schoolLabel,
                            selected: model.filters.campus == campus,
                            expands: true
                        ) {
                            model.selectCampus(campus)
                            wingFilter = .all
                            Task { await model.autoQueryIfNeeded() }
                        }
                    }
                }

                Text("日期")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        PocketHaptics.selection()
                        draftDate = CampusClock.date(model.filters.day) ?? .now
                        showDatePicker = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .foregroundStyle(appearance.resolvedAccentColor)
                            Text(ClassroomPresentation.datePillLabel(for: model.filters.day))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .modifier(PocketSurface(shape: Capsule(), role: .control, interactive: true, usesGlass: true))
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(PocketPressButtonStyle(pressedScale: 0.98))
                    .accessibilityLabel("选择查询日期 \(ClassroomPresentation.datePillLabel(for: model.filters.day))")

                    dateSteppers(transparent: transparent)
                }

                Text("快捷时段")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(ClassroomPeriodGroup.allCases) { group in
                        presetChip(group, transparent: transparent)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("当前条件")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .center, spacing: 10) {
                        Text(conditionSummary)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("筛选") {
                            PocketHaptics.selection()
                            showFilterSheet = true
                        }
                        .pocketSecondaryButton()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dateSteppers(transparent: Bool) -> some View {
        let buttons = HStack(spacing: 6) {
            CampusIconButton(icon: "chevron.left", label: "前一天") {
                model.moveDate(by: -1)
                Task { await model.autoQueryIfNeeded() }
            }
            CampusIconButton(icon: "chevron.right", label: "后一天") {
                model.moveDate(by: 1)
                Task { await model.autoQueryIfNeeded() }
            }
        }
        if #available(iOS 26.0, *), transparent {
            GlassEffectContainer(spacing: 6) { buttons }
        } else {
            buttons
        }
    }

    private func presetChip(_ group: ClassroomPeriodGroup, transparent: Bool) -> some View {
        let state = ClassroomPresentation.groupSelectionState(selected: model.filters.periods, group: group)
        let selected = state == .all
        let partial = state == .partial
        let accent = appearance.resolvedAccentColor
        let chipTint: Color? = if transparent {
            selected ? accent.opacity(scheme == .dark ? 0.36 : 0.24) : (partial ? accent.opacity(0.12) : nil)
        } else {
            selected ? accent.opacity(scheme == .dark ? 0.26 : 0.16) : (partial ? accent.opacity(0.08) : PocketStyle.card)
        }
        let shape = RoundedRectangle(cornerRadius: 14)

        return Button {
            PocketHaptics.selection()
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                model.choosePreset(group)
            }
            Task { await model.autoQueryIfNeeded() }
        } label: {
            HStack(spacing: 4) {
                if partial {
                    Image(systemName: "minus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accent)
                }
                VStack(spacing: 1) {
                    Text(group.label)
                        .font(.subheadline.weight(.semibold))
                    Text(group.rangeLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(selected ? accent : .secondary)
                }
            }
            .foregroundStyle(selected ? accent : Color.primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .modifier(PocketSurface(
                shape: shape,
                role: .control,
                tint: chipTint,
                interactive: true,
                usesGlass: true,
                showsBorder: false
            ))
            .overlay {
                if transparent {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                selected ? accent.opacity(0.75) : Color.white.opacity(scheme == .dark ? 0.36 : 0.85),
                                Color.white.opacity(scheme == .dark ? 0.08 : 0.16),
                                (selected || partial ? accent : Color.primary).opacity(selected ? 0.40 : 0.12),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: selected ? 1.0 : 0.85
                    )
                } else {
                    shape.strokeBorder(
                        selected ? accent.opacity(0.65) : (partial ? accent.opacity(0.35) : Color.primary.opacity(0.10)),
                        lineWidth: selected ? 1.1 : 0.75
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96))
        .accessibilityLabel("\(group.label) \(group.rangeLabel) 节")
        .accessibilityValue(selected ? "已全选" : (partial ? "部分选中" : "未选"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var conditionSummary: String {
        var parts = [
            model.filters.campus.schoolLabel,
            model.filters.day,
            model.filters.building == ClassroomFilters.allBuildings ? "全部教学楼" : model.filters.building,
        ]
        if model.filters.campus == .guzhenkou, wingFilter != .all {
            parts.append(wingFilter.label)
        }
        if model.filters.periods.isEmpty {
            parts.append("未选节次")
        } else {
            parts.append("第 \(ClassroomPresentation.formatPeriods(model.filters.periods)) 节")
        }
        return parts.joined(separator: " · ")
    }

    private func queryActionsCard(hasCurrentResult: Bool) -> some View {
        let status: String = if model.isLoading && hasCurrentResult {
            "更新中 · 上次结果仍可查看"
        } else if model.isLoading {
            "正在查询"
        } else if model.lastError != nil && hasCurrentResult {
            "更新失败 · 已保留上次结果"
        } else if model.lastError != nil {
            "查询失败"
        } else if hasCurrentResult {
            "结果已就绪"
        } else if model.latestResult != nil {
            "条件已更改，请查询"
        } else if model.filters.periods.isEmpty {
            "至少选择一节。"
        } else {
            "正在准备查询"
        }

        let buttonTitle: String = if model.isLoading {
            "查询中…"
        } else if model.lastError != nil {
            "重试"
        } else if hasCurrentResult {
            "刷新"
        } else {
            "查询"
        }

        return PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(status)
                    .font(.subheadline.weight(.medium))
                if let issue = model.lastError {
                    Text("\(issue.title)。\(issue.detail)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if model.isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(appearance.resolvedAccentColor)
                }
                Button {
                    PocketHaptics.impactLight()
                    Task { await model.query() }
                } label: {
                    Label(buttonTitle, systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .pocketPrimaryButton()
                .disabled(model.isLoading || model.filters.periods.isEmpty)
            }
        }
    }

    private func resultSummaryCard(_ result: ClassroomAvailability) -> some View {
        let freeCount = result.availableRooms.count
        let totalCount = result.rooms.count
        let freeRatio = totalCount > 0 ? Double(freeCount) / Double(totalCount) : 0
        let pct = min(100, max(0, Int((freeRatio * 100.0).rounded())))
        let occupied = max(0, totalCount - freeCount)
        let status: String = if model.isLoading {
            "更新中 · 保留上次结果"
        } else if model.lastError != nil {
            "更新失败 · 保留上次结果"
        } else {
            "已更新"
        }
        let timestamp = ClassroomPresentation.shanghaiClockTimestamp(result.fetchedAt)
        let accent = appearance.resolvedAccentColor

        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    RatioRingBadge(
                        fraction: freeRatio,
                        centerText: "\(pct)%",
                        ringColor: accent
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 10) {
                            Text("空闲 \(freeCount)")
                                .font(.title3.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
                            Text("共 \(totalCount) 间")
                                .font(.title3.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                        Text("读取于 \(timestamp) · \(status)")
                            .font(.caption)
                            .foregroundStyle(model.lastError != nil ? .red : .secondary)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Toggle("仅看空闲", isOn: $onlyAvailable)
                            .labelsHidden()
                            .tint(accent)
                            .disabled(totalCount == 0)
                            .accessibilityLabel("仅看空闲")
                        Text("仅看空闲")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }

                if totalCount > 0 {
                    SegmentedRatioBar(
                        segments: [
                            ClassroomRatioSegment(
                                label: "空闲",
                                value: Double(freeCount),
                                color: accent,
                                valueText: "\(freeCount) 间"
                            ),
                            ClassroomRatioSegment(
                                label: "占用",
                                value: Double(occupied),
                                color: Color.secondary.opacity(scheme == .dark ? 0.40 : 0.30),
                                valueText: "\(occupied) 间"
                            ),
                        ],
                        showLegend: true,
                        barHeight: 7
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func resultGroupsSection(_ result: ClassroomAvailability, rawHasRooms: Bool) -> some View {
        if result.rooms.isEmpty {
            let notice = (rawHasRooms && wingFilter != .all)
                ? "没有符合分类的教室。"
                : "学校未返回教室目录，无法判断空闲情况。"
            PocketCard {
                Text(notice)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else {
            let groups = ClassroomPresentation.displayGroups(for: result.rooms, onlyAvailable: onlyAvailable)
            let freeCount = result.availableRooms.count
            if freeCount == 0 && !onlyAvailable {
                PocketCard {
                    Text("所选节次无空闲，以下房间均为占用。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if groups.isEmpty {
                PocketCard {
                    Text("没有空闲教室。关闭“仅看空闲”查看占用。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        buildingHeader(group)
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 100), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(group.rooms) { room in
                                roomCell(room, result: result)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func buildingHeader(_ group: BuildingRoomGroup) -> some View {
        let accent = appearance.resolvedAccentColor
        let occupied = max(0, group.totalCount - group.freeCount)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.building)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("空闲 \(group.freeCount) / 共 \(group.totalCount)")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            SegmentedRatioBar(
                segments: [
                    ClassroomRatioSegment(label: "空闲", value: Double(group.freeCount), color: accent),
                    ClassroomRatioSegment(
                        label: "占用",
                        value: Double(occupied),
                        color: Color.secondary.opacity(scheme == .dark ? 0.35 : 0.25)
                    ),
                ],
                showLegend: false,
                barHeight: 4
            )
        }
    }

    private func roomCell(_ room: AvailableClassroom, result: ClassroomAvailability) -> some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let shape = RoundedRectangle(cornerRadius: 14)
        let tint: Color = if transparent {
            room.available
                ? Color(red: 0.16, green: 0.62, blue: 0.34).opacity(scheme == .dark ? 0.28 : 0.16)
                : Color.primary.opacity(scheme == .dark ? 0.08 : 0.04)
        } else {
            if room.available {
                scheme == .dark
                    ? Color(red: 0x20 / 255.0, green: 0x3B / 255.0, blue: 0x2D / 255.0)
                    : Color(red: 0xE8 / 255.0, green: 0xF3 / 255.0, blue: 0xEA / 255.0)
            } else {
                scheme == .dark
                    ? Color(red: 0x30 / 255.0, green: 0x32 / 255.0, blue: 0x36 / 255.0)
                    : Color(red: 0xF0 / 255.0, green: 0xEF / 255.0, blue: 0xF1 / 255.0)
            }
        }
        let statusColor: Color = if room.available {
            scheme == .dark
                ? Color(red: 0xB2 / 255.0, green: 0xD8 / 255.0, blue: 0xB9 / 255.0)
                : Color(red: 0x2B / 255.0, green: 0x67 / 255.0, blue: 0x37 / 255.0)
        } else {
            .secondary
        }
        let statusText = room.available ? "空闲" : "占用"

        return Button {
            PocketHaptics.selection()
            selectedRoomDetail = RoomDetailSelection(
                room: room,
                query: result.query ?? model.filters
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(room.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(statusText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusColor)
                    Spacer(minLength: 0)
                    if let capacity = room.capacity {
                        Text("\(capacity)座")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .modifier(PocketSurface(shape: shape, role: .card, tint: tint, interactive: true, usesGlass: true))
            .contentShape(shape)
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.97))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(room.name)，\(room.building)，\(statusText)")
    }

    private var datePickerSheet: some View {
        NavigationStack {
            PageScroll(maxWidth: 480) {
                PocketCard {
                    DatePicker(
                        "查询日期",
                        selection: $draftDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .tint(appearance.resolvedAccentColor)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                    .environment(\.calendar, CampusClock.calendar)
                    .environment(\.timeZone, CampusClock.timeZone)
                }
            }
            .navigationTitle("选择日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showDatePicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") {
                        model.selectDate(draftDate)
                        showDatePicker = false
                        Task { await model.autoQueryIfNeeded() }
                    }
                }
            }
        }
    }
}

private struct RoomDetailSelection: Identifiable {
    var id: String { room.id }
    let room: AvailableClassroom
    let query: ClassroomFilters
}

private struct ClassroomRoomDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let selection: RoomDetailSelection

    var body: some View {
        let room = selection.room
        let campusText = room.campus.isEmpty ? selection.query.campus.schoolLabel : room.campus
        let badgeBG: Color = if room.available {
            scheme == .dark
                ? Color(red: 0x20 / 255.0, green: 0x3B / 255.0, blue: 0x2D / 255.0)
                : Color(red: 0xE8 / 255.0, green: 0xF3 / 255.0, blue: 0xEA / 255.0)
        } else {
            scheme == .dark
                ? Color(red: 0x30 / 255.0, green: 0x32 / 255.0, blue: 0x36 / 255.0)
                : Color(red: 0xF0 / 255.0, green: 0xEF / 255.0, blue: 0xF1 / 255.0)
        }
        let badgeFG: Color = if room.available {
            scheme == .dark
                ? Color(red: 0xB2 / 255.0, green: 0xD8 / 255.0, blue: 0xB9 / 255.0)
                : Color(red: 0x2B / 255.0, green: 0x67 / 255.0, blue: 0x37 / 255.0)
        } else {
            .secondary
        }

        return NavigationStack {
            PageScroll(maxWidth: 480) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("教学楼", value: room.building)
                        LabeledContent("校区", value: campusText)
                        LabeledContent("容量", value: room.capacity.map { "\($0) 人" } ?? "容量未知")
                        LabeledContent("日期", value: selection.query.day)
                        LabeledContent("节次", value: "第 \(ClassroomPresentation.formatPeriods(selection.query.periods)) 节")
                        Divider()
                        HStack {
                            Text("当前状态")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(room.available ? "空闲" : "占用")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(badgeFG)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(badgeBG, in: Capsule())
                        }
                    }
                }
            }
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ClassroomFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appearance) private var appearance

    let campus: CampusChoice
    let buildings: [String]
    let isLoading: Bool
    let hasCampusResult: Bool
    let onApply: (String, Set<Int>, ZhuoyueWingFilter, Bool) -> Void
    let onQueryAll: (Set<Int>, ZhuoyueWingFilter, Bool) -> Void

    @State private var draftBuilding: String
    @State private var draftPeriods: Set<Int>
    @State private var draftWingFilter: ZhuoyueWingFilter
    @State private var draftCustomPeriodsExplicitlySelected = false
    @State private var showBuildingPicker = false

    init(
        campus: CampusChoice,
        buildings: [String],
        initialBuilding: String,
        initialPeriods: Set<Int>,
        initialWingFilter: ZhuoyueWingFilter,
        isLoading: Bool,
        hasCampusResult: Bool,
        onApply: @escaping (String, Set<Int>, ZhuoyueWingFilter, Bool) -> Void,
        onQueryAll: @escaping (Set<Int>, ZhuoyueWingFilter, Bool) -> Void
    ) {
        self.campus = campus
        self.buildings = buildings
        self.isLoading = isLoading
        self.hasCampusResult = hasCampusResult
        self.onApply = onApply
        self.onQueryAll = onQueryAll
        _draftBuilding = State(initialValue: initialBuilding)
        _draftPeriods = State(initialValue: initialPeriods)
        _draftWingFilter = State(initialValue: initialWingFilter)
    }

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 640) {
                VStack(alignment: .leading, spacing: 14) {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("教学楼")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Button {
                                PocketHaptics.selection()
                                showBuildingPicker = true
                            } label: {
                                HStack {
                                    Text(draftBuilding == ClassroomFilters.allBuildings ? "全部教学楼" : draftBuilding)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.forward")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .pocketSecondaryButton()

                            if campus == .guzhenkou {
                                Divider()
                                Text("卓越楼栋")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    ForEach(ZhuoyueWingFilter.allCases) { wing in
                                        PocketChip(
                                            title: wing.label,
                                            selected: draftWingFilter == wing,
                                            expands: true
                                        ) {
                                            draftWingFilter = wing
                                        }
                                    }
                                }
                            }
                        }
                    }

                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("自选节次")
                                .font(.headline)
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 64), spacing: 8)],
                                spacing: 8
                            ) {
                                ForEach(1...13, id: \.self) { period in
                                    PocketChip(
                                        title: "\(period)",
                                        selected: draftPeriods.contains(period),
                                        expands: true
                                    ) {
                                        if draftPeriods.remove(period) == nil {
                                            draftPeriods.insert(period)
                                        }
                                        draftCustomPeriodsExplicitlySelected = true
                                    }
                                    .accessibilityLabel("第 \(period) 节")
                                }
                            }
                            HStack(spacing: 10) {
                                Button("全选") {
                                    draftPeriods = Set(1...13)
                                    draftCustomPeriodsExplicitlySelected = true
                                }
                                .pocketSecondaryButton()
                                Button("清空") {
                                    draftPeriods = []
                                    draftCustomPeriodsExplicitlySelected = true
                                }
                                .pocketSecondaryButton()
                            }
                            Text(
                                draftPeriods.isEmpty
                                    ? "至少选择一节。"
                                    : "第 \(ClassroomPresentation.formatPeriods(draftPeriods)) 节 · 共 \(draftPeriods.count) 节"
                            )
                            .font(.caption.weight(.medium))
                            .foregroundStyle(draftPeriods.isEmpty ? Color.red : Color.secondary)
                        }
                    }

                    HStack(spacing: 10) {
                        Button("取消") { dismiss() }
                            .pocketSecondaryButton()
                            .frame(maxWidth: .infinity)
                        Button("应用") {
                            onApply(draftBuilding, draftPeriods, draftWingFilter, draftCustomPeriodsExplicitlySelected)
                        }
                        .pocketPrimaryButton()
                        .frame(maxWidth: .infinity)
                        .disabled(draftPeriods.isEmpty)
                    }
                }
            }
            .navigationTitle("详细筛选")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showBuildingPicker) {
                BuildingPickerSheet(
                    buildings: buildings,
                    selected: draftBuilding,
                    isLoading: isLoading,
                    hasCampusResult: hasCampusResult,
                    canQueryAll: !draftPeriods.isEmpty && !isLoading,
                    onSelect: { choice in
                        draftBuilding = choice
                        showBuildingPicker = false
                    },
                    onQueryAll: {
                        showBuildingPicker = false
                        onQueryAll(draftPeriods, draftWingFilter, draftCustomPeriodsExplicitlySelected)
                    }
                )
            }
        }
    }
}

private struct BuildingPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appearance) private var appearance

    let buildings: [String]
    let selected: String
    let isLoading: Bool
    let hasCampusResult: Bool
    let canQueryAll: Bool
    let onSelect: (String) -> Void
    let onQueryAll: () -> Void

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 520) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if isLoading && buildings.count <= 1 {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("教学楼加载中…")
                                    .font(.subheadline)
                            }
                            .padding(.vertical, 12)
                        } else if buildings.count <= 1 {
                            Text(hasCampusResult ? "没有可选教学楼，先用“全部教学楼”查看。" : "先查询“全部教学楼”，再选择。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(buildings, id: \.self) { option in
                                Button {
                                    PocketHaptics.selection()
                                    onSelect(option)
                                } label: {
                                    HStack {
                                        Image(systemName: selected == option ? "largecircle.fill.circle" : "circle")
                                            .foregroundStyle(selected == option ? appearance.resolvedAccentColor : .secondary)
                                        Text(option == ClassroomFilters.allBuildings ? "全部教学楼" : option)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if option != buildings.last {
                                    Divider()
                                }
                            }
                        }

                        Button("查询全部教学楼") {
                            onQueryAll()
                        }
                        .pocketPrimaryButton()
                        .disabled(!canQueryAll)
                    }
                }
            }
            .navigationTitle("选择教学楼")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ClassroomRatioSegment: Identifiable {
    var id: String { label }
    let label: String
    let value: Double
    let color: Color
    var valueText: String? = nil
}

private struct RatioRingBadge: View {
    @Environment(\.colorScheme) private var scheme
    let fraction: Double
    let centerText: String
    let ringColor: Color

    var body: some View {
        let clamped = min(1, max(0, fraction))
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(scheme == .dark ? 0.30 : 0.20), lineWidth: 6)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(centerText)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(width: 52, height: 52)
    }
}

private struct SegmentedRatioBar: View {
    @Environment(\.colorScheme) private var scheme
    let segments: [ClassroomRatioSegment]
    let showLegend: Bool
    let barHeight: CGFloat

    var body: some View {
        let positive = segments.filter { $0.value > 0 }
        let total = positive.reduce(0) { $0 + $1.value }

        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let width = max(0, proxy.size.width)
                let spacing: CGFloat = positive.count > 1 ? 2 : 0
                let availableWidth = max(0, width - spacing * CGFloat(max(0, positive.count - 1)))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(scheme == .dark ? 0.25 : 0.16))
                    if total > 0 {
                        HStack(spacing: spacing) {
                            ForEach(positive) { segment in
                                let fraction = max(0.02, segment.value / total)
                                Capsule()
                                    .fill(segment.color)
                                    .frame(width: availableWidth * fraction)
                            }
                        }
                    }
                }
            }
            .frame(height: barHeight)
            .clipShape(Capsule())

            if showLegend {
                HStack(spacing: 14) {
                    ForEach(segments) { segment in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(segment.color)
                                .frame(width: 8, height: 8)
                            Text(segment.valueText.map { "\(segment.label) \($0)" } ?? segment.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
