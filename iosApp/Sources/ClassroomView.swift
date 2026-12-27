import SwiftUI

struct ClassroomView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: ClassroomModel
    @State private var onlyAvailable = true
    @State private var roomDetail: RoomDetailSelection?
    @State private var showDatePicker = false

    private var day: Binding<Date> {
        Binding(get: { CampusClock.date(model.filters.day) ?? .now }, set: { newDate in
            model.selectDate(newDate)
            showDatePicker = false
        })
    }

    var body: some View {
        PageScroll(maxWidth: 820) {
            LazyVStack(alignment: .leading, spacing: 12) {
                filters
                resultsMeta
                results
            }
        }
        .navigationTitle("空闲教室")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.refreshSelection(forceDirectory: true) }
                } label: {
                    if model.isLoading { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .accessibilityLabel("刷新")
                .disabled(model.isLoading)
            }
        }
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
        .onAppear { model.prepareForVisit() }
        .task(id: model.filters) {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, !model.hasCurrentResult else { return }
            await model.refreshSelection()
        }
        .onChange(of: model.filters) { _, _ in roomDetail = nil }
        .sheet(item: $roomDetail) { ClassroomRoomDetailSheet(selection: $0, model: model) }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                DatePicker("选择日期", selection: day, displayedComponents: [.date])
                    .datePickerStyle(.graphical)
                    .padding()
                    .environment(\.calendar, CampusClock.calendar)
                    .environment(\.timeZone, CampusClock.timeZone)
                    .navigationTitle("查询日期")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showDatePicker = false }
                        }
                    }
            }
            .presentationDetents([.medium])
        }
    }

    private var filters: some View {
        PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack { campus; Spacer(minLength: 8); freeToggle }
                    VStack(alignment: .leading, spacing: 8) { campus; freeToggle }
                }
                HStack(spacing: 8) {
                    Button {
                        showDatePicker = true
                    } label: {
                        Text(model.filters.day)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .overlay {
                                Capsule().strokeBorder(Color.primary.opacity(scheme == .dark ? 0.20 : 0.16), lineWidth: 0.85)
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查询日期 \(model.filters.day)")

                    Button { model.moveDate(by: -1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("前一天")

                    Button { model.moveDate(by: 1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("后一天")
                }

                buildings

                VStack(alignment: .leading, spacing: 4) {
                    let periodSummary = ClassroomPresentation.formatPeriods(model.filters.periods)
                    Text(periodSummary.isEmpty ? "节次" : "节次 · 第 \(periodSummary) 节")
                        .font(.subheadline.weight(.medium))
                    Text("点按或左右划选 · 再次划选可取消")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(ClassroomPeriodGroup.allCases) { group in
                        PocketChip(
                            title: "\(group.label) \(group.rangeLabel)",
                            selected: ClassroomPresentation.groupSelectionState(selected: model.filters.periods, group: group) == .all,
                            horizontalPadding: 12
                        ) { model.choosePreset(group) }
                    }
                    Button("清空") { model.setInlinePeriods([]) }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(model.filters.periods.isEmpty ? Color.secondary.opacity(0.5) : appearance.resolvedAccentColor)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .disabled(model.filters.periods.isEmpty)
                }

                ClassroomPeriodGrid(selected: model.filters.periods, toggle: model.togglePeriod, commit: model.setInlinePeriods)
            }
        }
    }

    private var campus: some View {
        HStack(spacing: 6) {
            ForEach(CampusChoice.allCases) { campus in
                PocketChip(title: campus.name, selected: model.filters.campus == campus, horizontalPadding: 14) {
                    model.selectCampus(campus)
                }
            }
        }
    }

    private var freeToggle: some View {
        Toggle("仅看空闲", isOn: $onlyAvailable)
            .font(.subheadline)
            .fixedSize()
            .tint(appearance.resolvedAccentColor)
    }

    private var buildings: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(model.buildings, id: \.self) { building in
                        PocketChip(
                            title: building == ClassroomFilters.allBuildings && model.buildings.count > 1 ? "全部教学楼" : building,
                            selected: model.filters.building == building,
                            horizontalPadding: 14
                        ) {
                            model.selectBuilding(building)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .scrollIndicators(.hidden)
            .pocketHorizontalScrollFade()
            .accessibilityIdentifier("classroom.buildings")

            if model.filters.campus == .guzhenkou,
               model.buildings.contains("卓越教学楼"),
               [ClassroomFilters.allBuildings, "卓越教学楼"].contains(model.filters.building) {
                PocketFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(ZhuoyueWingFilter.allCases) { wing in
                        PocketChip(
                            title: wing.label,
                            selected: model.wingFilter == wing,
                            horizontalPadding: 14
                        ) {
                            model.selectWing(wing)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var resultsMeta: some View {
        if let result = model.matchingResult {
            let visible = ClassroomPresentation.filterZhuoyueWing(result, campus: model.filters.campus, filter: model.wingFilter)
            let freeCount = visible.rooms.filter(\.available).count
            let stamp = ClassroomPresentation.shanghaiClockTimestamp(result.fetchedAt).prefix(11)
            Text("读取于 \(stamp) · 空闲 \(freeCount) / 共 \(visible.rooms.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var results: some View {
        if model.lastError == .closedSource || !EditionViews.online {
            StatePanel(title: "公开版暂不提供", detail: PocketIssue.closedSource.detail, icon: "lock")
        } else if let result = model.matchingResult {
            let visible = ClassroomPresentation.filterZhuoyueWing(result, campus: model.filters.campus, filter: model.wingFilter)
            if let issue = model.lastError {
                Text(issue.detail).font(.footnote).foregroundStyle(.orange)
            }
            roomGroups(visible.rooms, directory: false)
        } else if model.filters.periods.isEmpty && !model.directoryRooms.isEmpty {
            roomGroups(model.directoryRooms, directory: true)
        } else if let issue = model.lastError {
            StatePanel(title: issue.title, detail: issue.detail, icon: "exclamationmark.circle")
        } else if model.isLoading {
            PocketDelayedLoader(isLoading: true) { PocketListSkeleton(rows: 4) }
        } else if model.filters.periods.isEmpty {
            StatePanel(title: "当前筛选下暂无教室目录", detail: "切换校区或楼栋后再试。", icon: "building.2")
        }
    }

    @ViewBuilder
    private func roomGroups(_ rooms: [AvailableClassroom], directory: Bool) -> some View {
        let groups = ClassroomPresentation.displayGroups(for: rooms, onlyAvailable: !directory && onlyAvailable)
        if groups.isEmpty {
            if rooms.isEmpty {
                StatePanel(title: "暂无教室", detail: "当前筛选条件未返回教室信息。", icon: "building.2")
            } else {
                StatePanel(
                    title: "所选节次没有空闲教室",
                    detail: "可以显示全部教室查看占用情况。",
                    icon: "door.left.hand.closed",
                    actionLabel: onlyAvailable ? "显示全部教室" : nil
                ) {
                    onlyAvailable = false
                }
            }
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(group.building)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(directory ? "共 \(group.totalCount)" : "空闲 \(group.freeCount) / 共 \(group.totalCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ClassroomRoomGrid(accessibility: typeSize.isAccessibilitySize) {
                    ForEach(group.rooms) { room in
                        let isFree = !directory && room.available
                        let displayRoomName = (group.building == "卓越教学楼" && room.name.hasPrefix("卓越"))
                            ? String(room.name.dropFirst(2))
                            : room.name
                        let roomBG: Color = if isFree {
                            scheme == .dark ? Color(red: 0.13, green: 0.21, blue: 0.16) : Color.green.opacity(0.11)
                        } else {
                            scheme == .dark ? Color.white.opacity(0.06) : Color.secondary.opacity(0.10)
                        }
                        Button {
                            roomDetail = RoomDetailSelection(room: room, query: model.filters)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(displayRoomName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let capacity = room.capacity {
                                    Text("\(capacity) 人")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Text(directory ? "查看课表" : (room.available ? "空闲" : "占用"))
                                    .font(.caption)
                                    .foregroundStyle(isFree ? (scheme == .dark ? Color(red: 0.72, green: 0.88, blue: 0.76) : Color.green) : Color.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity, alignment: .topLeading)
                            .background(roomBG, in: PocketStyle.continuous(14))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
