import SwiftUI

struct ClassroomView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: ClassroomModel
    @State private var onlyAvailable = true
    @State private var roomDetail: RoomDetailSelection?

    private var day: Binding<Date> {
        Binding(get: { CampusClock.date(model.filters.day) ?? .now }, set: model.selectDate)
    }

    var body: some View {
        PageScroll(maxWidth: 820) {
            LazyVStack(alignment: .leading, spacing: 10) {
                filters
                buildings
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
    }

    private var filters: some View {
        PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack { campus; Spacer(); freeToggle }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 6) { campus; freeToggle }
                }
                HStack {
                    DatePicker("日期", selection: day, displayedComponents: [.date])
                        .labelsHidden()
                        .accessibilityLabel("查询日期")
                    Spacer(minLength: 4)
                    Button { model.moveDate(by: -1) } label: {
                        Image(systemName: "chevron.left").frame(minWidth: 30, minHeight: 32)
                    }.accessibilityLabel("前一天")
                    Button { model.moveDate(by: 1) } label: {
                        Image(systemName: "chevron.right").frame(minWidth: 30, minHeight: 32)
                    }.accessibilityLabel("后一天")
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(ClassroomPeriodGroup.allCases) { group in
                            PocketChip(
                                title: group.label,
                                selected: ClassroomPresentation.groupSelectionState(selected: model.filters.periods, group: group) == .all
                            ) { model.choosePreset(group) }
                        }
                        Button("清空") { model.setInlinePeriods([]) }
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(model.filters.periods.isEmpty)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .pocketGlassGroup()
                }
                .scrollIndicators(.hidden)
                .pocketHorizontalScrollFade()
                ClassroomPeriodGrid(selected: model.filters.periods, toggle: model.togglePeriod, commit: model.setInlinePeriods)
            }
        }
    }

    private var campus: some View {
        HStack(spacing: 6) {
            ForEach(CampusChoice.allCases) { campus in
                PocketChip(title: campus.schoolLabel, selected: model.filters.campus == campus) {
                    model.selectCampus(campus)
                }
            }
        }
        .pocketGlassGroup()
    }

    private var freeToggle: some View {
        Toggle("仅看空闲", isOn: $onlyAvailable).font(.subheadline)
    }

    private var buildings: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(model.buildings, id: \.self) { building in
                    PocketChip(title: building, selected: model.filters.building == building) {
                        model.selectBuilding(building)
                    }
                }
                if model.filters.campus == .guzhenkou,
                   model.buildings.contains("卓越教学楼"),
                   [ClassroomFilters.allBuildings, "卓越教学楼"].contains(model.filters.building) {
                    Divider().frame(height: 24)
                    ForEach([ZhuoyueWingFilter.a, .b]) { wing in
                        PocketChip(title: wing.label, selected: model.wingFilter == wing) {
                            model.selectWing(model.wingFilter == wing ? .all : wing)
                        }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .pocketGlassGroup()
        }
        .scrollIndicators(.hidden)
        .pocketHorizontalScrollFade()
        .accessibilityIdentifier("classroom.buildings")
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
            VStack(alignment: .leading, spacing: 6) {
                Text(directory ? "\(group.building) · \(group.totalCount) 间" : "\(group.building) · 空闲 \(group.freeCount)/\(group.totalCount)")
                    .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ClassroomRoomGrid(accessibility: typeSize.isAccessibilitySize) {
                    ForEach(group.rooms) { room in
                        Button {
                            roomDetail = RoomDetailSelection(room: room, query: model.filters)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(room.name).font(.subheadline.weight(.semibold))
                                if let capacity = room.capacity { Text("\(capacity) 人").font(.caption) }
                                Text(directory ? "查看课表" : (room.available ? "空闲" : "占用")).font(.caption)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(7)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background((!directory && room.available ? Color.green : Color.secondary).opacity(0.11),
                                        in: PocketStyle.continuous(PocketStyle.Radius.nested))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
