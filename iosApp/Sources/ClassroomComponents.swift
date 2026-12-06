import SwiftUI

struct RoomDetailSelection: Identifiable {
    var id: String { room.id }
    let room: AvailableClassroom
    let query: ClassroomFilters
}

struct ClassroomRoomDetailSheet: View {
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

struct ClassroomFilterSheet: View {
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

struct BuildingPickerSheet: View {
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

struct ClassroomRatioSegment: Identifiable {
    var id: String { label }
    let label: String
    let value: Double
    let color: Color
    var valueText: String? = nil
}

struct RatioRingBadge: View {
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

struct SegmentedRatioBar: View {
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
