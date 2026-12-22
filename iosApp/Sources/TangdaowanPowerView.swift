import Charts
import SwiftUI

struct PowerReadingCard: View {
    let title: String
    let reading: PowerEntry?
    let selected: Bool
    let subtitleWhenEmpty: String?
    let showCurrentBadge: Bool

    init(
        title: String,
        reading: PowerEntry?,
        selected: Bool = false,
        subtitleWhenEmpty: String? = nil,
        showCurrentBadge: Bool = false
    ) {
        self.title = title
        self.reading = reading
        self.selected = selected
        self.subtitleWhenEmpty = subtitleWhenEmpty
        self.showCurrentBadge = showCurrentBadge
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Label(title, systemImage: selected ? "checkmark.circle.fill" : "bolt")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if selected && showCurrentBadge {
                    Text("当前")
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text(reading.map { "\($0.kwh) 度" } ?? "未查询")
                .font(.headline.monospacedDigit())
                .contentTransition(.numericText())
            if let reading {
                Text("\(TangdaowanMeter.displayBuilding(reading.building)) · \(reading.room)")
                    .font(.caption)
                Text(reading.recordedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if let subtitleWhenEmpty {
                Text(subtitleWhenEmpty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .background(
            selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.09),
            in: PocketStyle.continuous(PocketStyle.Radius.control)
        )
        .overlay(
            PocketStyle.continuous(PocketStyle.Radius.control)
                .stroke(
                    selected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.22),
                    lineWidth: selected ? 1.5 : 1
                )
        )
        .contentShape(Rectangle())
    }
}

struct TangdaowanPowerView: View {
    private struct Draft {
        var building = ""
        var room = ""
        var kwh = ""
    }

    private static let collapsedHistoryLimit = 10

    let model: PowerModel
    var openOfficial: (() -> Void)?
    @State private var meter = TangdaowanMeter.room
    @State private var draft = Draft()
    @State private var savedDrafts: [TangdaowanMeter: Draft] = [:]
    @State private var showingBuildingPicker = false
    @State private var buildingSearch = ""
    @State private var showingRoomPrompt = false
    @State private var roomPromptDraft = ""
    @State private var autoPairedNotice: String?
    @State private var showClearSlotConfirm = false
    @State private var showClearHistoryConfirm = false
    @State private var selectedHistoryIndex: Int?
    @State private var showAllHistoryEntries = false
    @State private var amount = ""
    @State private var price = ""

    private var cleanBuilding: String { draft.building.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanRoom: String { draft.room.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var other: TangdaowanMeter { meter == .room ? .airConditioner : .room }
    private var filteredBuildings: [String] {
        model.buildings.filter { TangdaowanMeter.kind(of: $0) == meter }
    }
    private var selectedBuildingAvailable: Bool {
        !cleanBuilding.isEmpty &&
        TangdaowanMeter.kind(of: cleanBuilding) == meter &&
        (model.buildings.isEmpty || filteredBuildings.contains(cleanBuilding))
    }
    private var activeSnapshot: PowerEntry? {
        guard let latest = model.meters.latest(meter) else { return nil }
        guard latest.building.trimmingCharacters(in: .whitespacesAndNewlines) == cleanBuilding,
              latest.room.trimmingCharacters(in: .whitespacesAndNewlines) == cleanRoom else {
            return nil
        }
        return latest
    }
    private var currentHistoryPoints: [PowerEntry] {
        if !cleanBuilding.isEmpty && !cleanRoom.isEmpty {
            return model.meters.series(building: cleanBuilding, room: cleanRoom)
        }
        return model.meters.series(for: model.meters.latest(meter))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PocketUniformGrid(mode: .fixed(2), spacing: 8) {
                ForEach(TangdaowanMeter.allCases) { choice in
                    Button { selectMeter(choice) } label: {
                        PowerReadingCard(
                            title: choice.title,
                            reading: model.meters.latest(choice),
                            selected: choice == meter,
                            subtitleWhenEmpty: choice == meter ? "填写楼号房间查询" : "点击切换",
                            showCurrentBadge: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("power.meter.\(choice.rawValue)")
                    .accessibilityAddTraits(choice == meter ? .isSelected : [])
                }
            }
            editor
            if EditionViews.online, let snapshot = activeSnapshot {
                onlineResultCard(snapshot)
            }
            if EditionViews.online && !model.candidates.isEmpty {
                candidatesSection
            }
            history
            tools
        }
        .sheet(isPresented: $showingBuildingPicker) {
            buildingPickerSheet
        }
        .alert("填写房间号", isPresented: $showingRoomPrompt) {
            TextField("例如 101 或 1101", text: $roomPromptDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("确定") { commitRoom(roomPromptDraft) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请填写\(meter.title)对应的房间号。")
        }
        .confirmationDialog("清除\(meter.title)输入与读数？", isPresented: $showClearSlotConfirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                let targetMeter = meter
                Task {
                    await model.clearSlot(meter: targetMeter)
                    guard model.issue == nil else { return }
                    draft = Draft()
                    savedDrafts[targetMeter] = nil
                    autoPairedNotice = nil
                    selectedHistoryIndex = nil
                    showAllHistoryEntries = false
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除这块表保存的楼号、房间号和最近读数。查询历史会保留。")
        }
        .confirmationDialog("清空历史记录？", isPresented: $showClearHistoryConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                let target = historyTarget
                model.clearHistory(building: target.building, room: target.room)
                selectedHistoryIndex = nil
                showAllHistoryEntries = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            let target = historyTarget
            let label = [TangdaowanMeter.displayBuilding(target.building), target.room]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            Text("仅清空 \(label) 的近 \(currentHistoryPoints.count) 次查询历史与折线图，保留当前楼号与房间号。")
        }
        .onChange(of: model.hasRestored, initial: true) { _, restored in
            guard restored, draft.building.isEmpty, draft.room.isEmpty, savedDrafts.isEmpty else { return }
            let roomDraft = draftFor(.room)
            let acDraft = draftFor(.airConditioner)
            if roomDraft.building.isEmpty && roomDraft.room.isEmpty && !acDraft.building.isEmpty {
                meter = .airConditioner
                draft = acDraft
            } else {
                meter = TangdaowanMeter.kind(of: model.entry?.building ?? model.lastBuilding)
                draft = draftFor(meter)
            }
        }
        .onChange(of: model.buildings) { _, _ in
            if EditionViews.online {
                fillPairIfNeeded(from: savedDrafts[other] ?? draftFor(other))
            }
        }
        .task {
            await model.restore()
            if EditionViews.online {
                await model.loadBuildings()
                fillPairIfNeeded(from: savedDrafts[other] ?? draftFor(other))
            }
        }
    }

    private var historyTarget: (building: String, room: String) {
        if !cleanBuilding.isEmpty && !cleanRoom.isEmpty {
            return (cleanBuilding, cleanRoom)
        }
        if let latest = model.meters.latest(meter) {
            return (latest.building, latest.room)
        }
        return ("", "")
    }

    private func draftFor(_ kind: TangdaowanMeter) -> Draft {
        let storedInput = model.meters.input(for: kind)
        let latest = model.meters.latest(kind)
        if !storedInput.isEmpty {
            let kwh = (latest?.building == storedInput.building && latest?.room == storedInput.room)
                ? (latest?.kwh ?? "")
                : ""
            return Draft(building: storedInput.building, room: storedInput.room, kwh: kwh)
        }
        if let reading = latest {
            return Draft(building: reading.building, room: reading.room, kwh: reading.kwh)
        }
        if TangdaowanMeter.kind(of: model.lastBuilding) == kind {
            return Draft(building: model.lastBuilding, room: model.lastRoom)
        }
        return Draft()
    }

    private func selectMeter(_ next: TangdaowanMeter) {
        guard next != meter else { return }
        savedDrafts[meter] = draft
        let source = draft
        meter = next
        let existing = savedDrafts[next] ?? draftFor(next)
        draft = existing.building.isEmpty && existing.room.isEmpty ? draftFor(next) : existing
        autoPairedNotice = nil
        selectedHistoryIndex = nil
        showAllHistoryEntries = false
        model.invalidateQuery()
        fillPairIfNeeded(from: source)
    }

    private func fillPairIfNeeded(from source: Draft) {
        let cached = model.meters.knownBuildings
        let catalog = model.buildings.isEmpty ? (cached.isEmpty ? TangdaowanMeter.offlinePairBuildings : cached) : model.buildings
        guard cleanBuilding.isEmpty, cleanRoom.isEmpty,
              let match = meter.pairedBuilding(from: source.building, candidates: catalog) else { return }
        draft.building = match
        draft.room = source.room.trimmingCharacters(in: .whitespacesAndNewlines)
        savedDrafts[meter] = draft
        autoPairedNotice = meter == .airConditioner
            ? "已根据寝室楼号自动匹配对应空调表"
            : "已根据空调楼号自动匹配对应寝室表"
    }

    private func selectBuilding(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != cleanBuilding else { return }
        draft.building = trimmed
        savedDrafts[meter] = draft
        autoPairedNotice = nil
        selectedHistoryIndex = nil
        showAllHistoryEntries = false
        model.invalidateQuery()
        model.meters.saveInput(building: trimmed, room: cleanRoom, for: meter)
    }

    private func commitRoom(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != cleanRoom else { return }
        draft.room = trimmed
        savedDrafts[meter] = draft
        autoPairedNotice = nil
        selectedHistoryIndex = nil
        showAllHistoryEntries = false
        model.invalidateQuery()
        model.meters.saveInput(building: cleanBuilding, room: trimmed, for: meter)
    }

    private var editor: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 9) {
                Text(meter.title).font(.headline)
                if EditionViews.online {
                    Button {
                        if model.buildings.isEmpty && !model.buildingsBusy {
                            Task { await model.loadBuildings() }
                        }
                        showingBuildingPicker = true
                    } label: {
                        HStack {
                            Label(
                                !cleanBuilding.isEmpty
                                    ? "\(meter.title)楼号 \(cleanBuilding)"
                                    : (model.buildingsBusy ? "正在加载楼号…" : "选择\(meter.title)楼号"),
                                systemImage: "building.2"
                            )
                            .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .pocketSecondaryButton()
                    .disabled(model.busy || model.queryBusy)
                    .accessibilityIdentifier("power.selectBuilding")

                    if let autoPairedNotice {
                        Text(autoPairedNotice)
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                    if model.buildingsBusy {
                        ProgressView("正在加载楼号…").font(.caption)
                    } else if let problem = model.buildingsIssue {
                        HStack(spacing: 8) {
                            Text(problem).font(.footnote).foregroundStyle(.red)
                            Button("重试") { Task { await model.loadBuildings(force: true) } }
                                .font(.footnote.weight(.medium))
                        }
                    } else if !model.buildings.isEmpty && filteredBuildings.isEmpty {
                        Text("学校未返回\(meter.title)楼号。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !model.buildings.isEmpty && !cleanBuilding.isEmpty &&
                        !filteredBuildings.isEmpty && !selectedBuildingAvailable {
                        Text("上次保存的楼号不在学校当前列表里，请重新选择。")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        roomPromptDraft = cleanRoom
                        showingRoomPrompt = true
                    } label: {
                        HStack {
                            Label(cleanRoom.isEmpty ? "填写房间号" : "房间 \(cleanRoom)", systemImage: "door.left.hand.closed")
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "pencil")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .pocketSecondaryButton()
                    .disabled(model.busy || model.queryBusy)
                    .accessibilityIdentifier("power.editRoom")

                    Button {
                        Task { await model.query(building: cleanBuilding, room: cleanRoom) }
                    } label: {
                        Text("查询\(meter.title)")
                            .opacity(model.queryBusy ? 0 : 1)
                            .overlay {
                                if model.queryBusy {
                                    ProgressView().controlSize(.small).tint(.white)
                                }
                            }
                    }
                    .pocketPrimaryButton()
                    .disabled(model.busy || model.queryBusy || !selectedBuildingAvailable || cleanRoom.isEmpty)
                    .accessibilityIdentifier("power.query")

                    let hasSlotState = !cleanBuilding.isEmpty || !cleanRoom.isEmpty || model.meters.latest(meter) != nil
                    if hasSlotState || openOfficial != nil {
                        HStack {
                            if hasSlotState {
                                Button("清除本表输入与读数", role: .destructive) {
                                    showClearSlotConfirm = true
                                }
                                .font(.footnote)
                                .disabled(model.busy || model.queryBusy)
                            }
                            Spacer()
                            if let openOfficial {
                                Button("学校电量页面", action: openOfficial)
                                    .font(.footnote)
                            }
                        }
                    }

                    if let problem = model.queryIssue {
                        Text(problem).font(.footnote).foregroundStyle(.red)
                        if problem.contains("微信") {
                            Text("学校要求微信授权时，请稍后重试或使用学校官方入口。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    offlineManualFields
                    let hasSlotState = !cleanBuilding.isEmpty || !cleanRoom.isEmpty || model.meters.latest(meter) != nil
                    if hasSlotState {
                        Button("清除本表输入与读数", role: .destructive) {
                            showClearSlotConfirm = true
                        }
                        .font(.footnote)
                        .disabled(model.busy || model.queryBusy)
                    }
                }
                if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.footnote) }
            }
        }
    }

    @ViewBuilder
    private var offlineManualFields: some View {
        TextField("楼栋", text: $draft.building).textFieldStyle(.roundedBorder)
        TextField("房间", text: $draft.room).textFieldStyle(.roundedBorder)
        TextField("电量（度）", text: $draft.kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
        Button("保存手工记录") {
            let input = draft
            let startedOn = meter
            let kind = TangdaowanMeter.kind(of: input.building)
            Task {
                await model.save(building: input.building, room: input.room, kwh: input.kwh)
                guard model.issue == nil, startedOn == meter, kind != meter else { return }
                draft = draftFor(startedOn)
                selectMeter(kind)
                draft = input
                savedDrafts[kind] = input
            }
        }
        .pocketSecondaryButton()
        .disabled(model.busy || model.queryBusy)
    }

    private func onlineResultCard(_ snapshot: PowerEntry) -> some View {
        let points = currentHistoryPoints
        let deltaSummary: String? = if points.count >= 2 {
            TangdaowanPowerHistory.formatDeltaSummary(
                previous: points[points.count - 2],
                current: points[points.count - 1]
            )
        } else {
            nil
        }
        let status: String = if model.queryBusy {
            "\(meter.title) · 更新中 · 保留上次结果"
        } else if model.queryIssue != nil {
            "\(meter.title) · 更新失败 · 上次读取"
        } else {
            "\(meter.title) · 查询于 \(TangdaowanPowerHistory.formatQueryTime(snapshot.recordedAt))"
        }
        return PocketCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(snapshot.kwh) 度")
                    .font(.title.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                if let deltaSummary {
                    Text(deltaSummary)
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
                Text("\(snapshot.building) · \(snapshot.room)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var candidatesSection: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("该房间号对应多个房间，请选择：")
                    .font(.headline)
                ForEach(model.candidates) { candidate in
                    let rawBuilding = candidate.building.trimmingCharacters(in: .whitespacesAndNewlines)
                    let targetBuilding = rawBuilding.isEmpty ? cleanBuilding : rawBuilding
                    let nextBuilding = (model.buildings.isEmpty || filteredBuildings.contains(targetBuilding))
                        ? targetBuilding
                        : cleanBuilding
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.room).font(.subheadline.weight(.semibold))
                            Text("\(targetBuilding) · 编号 \(candidate.systemNo)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("选择") {
                            draft.building = nextBuilding
                            draft.room = candidate.room
                            savedDrafts[meter] = draft
                            autoPairedNotice = nil
                            selectedHistoryIndex = nil
                            showAllHistoryEntries = false
                            model.meters.saveInput(building: nextBuilding, room: candidate.room, for: meter)
                            Task { await model.query(building: nextBuilding, room: candidate.room) }
                        }
                        .pocketSecondaryButton()
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var buildingPickerSheet: some View {
        let keyword = buildingSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedBuildings = keyword.isEmpty
            ? filteredBuildings
            : filteredBuildings.filter { $0.localizedCaseInsensitiveContains(keyword) }
        return NavigationStack {
            Group {
                if model.buildingsBusy {
                    PocketDelayedLoader(isLoading: true) {
                        ScrollView {
                            PocketListSkeleton(rows: 8)
                                .padding()
                        }
                    }
                } else if let problem = model.buildingsIssue {
                    VStack(spacing: 12) {
                        Text(problem)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            Task { await model.loadBuildings(force: true) }
                        }
                        .pocketPrimaryButton()
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredBuildings.isEmpty {
                    VStack(spacing: 12) {
                        Text("学校未返回\(meter.title)楼号。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("重试") {
                            Task { await model.loadBuildings(force: true) }
                        }
                        .pocketPrimaryButton()
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if displayedBuildings.isEmpty {
                    ContentUnavailableView.search(text: keyword)
                } else {
                    List(displayedBuildings, id: \.self) { option in
                        Button {
                            selectBuilding(option)
                            showingBuildingPicker = false
                        } label: {
                            HStack(spacing: 12) {
                                Text(option)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if cleanBuilding == option {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $buildingSearch, prompt: "搜索楼号")
            .navigationTitle("选择\(meter.title)楼号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showingBuildingPicker = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("刷新") {
                        Task { await model.loadBuildings(force: true) }
                    }
                    .disabled(model.buildingsBusy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear { buildingSearch = "" }
    }

    @ViewBuilder
    private var history: some View {
        let points = currentHistoryPoints
        if !points.isEmpty || model.meters.issue != nil {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(meter.title)趋势（近 \(points.count)/\(TangdaowanPowerHistory.maxEntriesPerSeries) 次）")
                                .font(.headline)
                            Text("8 小时内重复查询自动更新最新记录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if !points.isEmpty {
                            Button("清空历史", role: .destructive) {
                                showClearHistoryConfirm = true
                            }
                            .font(.footnote)
                            .disabled(model.busy || model.queryBusy)
                        }
                    }
                    if let issue = model.meters.issue {
                        Text(issue).font(.footnote).foregroundStyle(.red)
                    }
                    if points.count >= 2 {
                        let safeIndex = min(max(0, selectedHistoryIndex ?? (points.count - 1)), points.count - 1)
                        let selectedEntry = points[safeIndex]
                        let prevEntry = safeIndex > 0 ? points[safeIndex - 1] : nil
                        HStack {
                            Text(TangdaowanPowerHistory.formatShortTime(selectedEntry.recordedAt))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let prevEntry,
                               let delta = TangdaowanPowerHistory.formatKwhDeltaShort(
                                   previousKwh: prevEntry.kwh,
                                   currentKwh: selectedEntry.kwh
                               ) {
                                Text(delta)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text("\(selectedEntry.kwh) 度")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        Chart(Array(points.enumerated()), id: \.offset) { index, point in
                            if let kwh = Double(point.kwh), kwh.isFinite {
                                AreaMark(
                                    x: .value("记录日期", point.recordedAt),
                                    y: .value("剩余电量", kwh)
                                )
                                .foregroundStyle(Color.accentColor.opacity(0.14))
                                LineMark(
                                    x: .value("记录日期", point.recordedAt),
                                    y: .value("剩余电量", kwh)
                                )
                                PointMark(
                                    x: .value("记录日期", point.recordedAt),
                                    y: .value("剩余电量", kwh)
                                )
                                .symbolSize(index == safeIndex ? 72 : 34)
                            }
                        }
                        .frame(height: 145)
                        .accessibilityLabel("历次剩余电量，\(points.count) 条记录")
                    } else if points.count == 1 {
                        Text("已记录第 1 次查询。间隔超过 8 小时再次查询后，将自动绘制电量变化折线图。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !points.isEmpty {
                        Divider()
                        let allIndices = Array(points.indices.reversed())
                        let visibleIndices = (showAllHistoryEntries || allIndices.count <= Self.collapsedHistoryLimit)
                            ? allIndices
                            : Array(allIndices.prefix(Self.collapsedHistoryLimit))
                        let safeIndex = min(max(0, selectedHistoryIndex ?? (points.count - 1)), points.count - 1)
                        VStack(spacing: 4) {
                            ForEach(visibleIndices, id: \.self) { index in
                                let entry = points[index]
                                let prev = index > 0 ? points[index - 1] : nil
                                let deltaText = prev.flatMap {
                                    TangdaowanPowerHistory.formatKwhDeltaShort(previousKwh: $0.kwh, currentKwh: entry.kwh)
                                } ?? "首次"
                                let isRowSelected = points.count >= 2 && index == safeIndex
                                Button {
                                    if points.count >= 2 { selectedHistoryIndex = index }
                                } label: {
                                    HStack {
                                        Text(TangdaowanPowerHistory.formatShortTime(entry.recordedAt))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(deltaText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text("\(entry.kwh) 度")
                                            .font(.subheadline.weight(.medium).monospacedDigit())
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        isRowSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: PocketStyle.continuous(PocketStyle.Radius.nested)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            if allIndices.count > Self.collapsedHistoryLimit {
                                Button(showAllHistoryEntries ? "收起至最近 \(Self.collapsedHistoryLimit) 条" : "展开全部 \(allIndices.count) 条记录") {
                                    showAllHistoryEntries.toggle()
                                }
                                .font(.footnote)
                                .padding(.top, 4)
                            }
                        }
                    }
                }
            }
        }
    }

    private var tools: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                if EditionViews.online {
                    DisclosureGroup("手工记录电量") {
                        VStack(alignment: .leading, spacing: 9) {
                            offlineManualFields
                        }
                        .padding(.top, 6)
                    }
                }
                DisclosureGroup("充值电量估算") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("拟充值金额（元）", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        TextField("每度单价（元）", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("计算估算电量") { model.calculate(amount: amount, price: price) }.pocketSecondaryButton()
                        if let estimate = model.estimate { Text("约 \(estimate) 度") }
                        if let issue = model.estimateIssue { Text(issue).foregroundStyle(.red).font(.footnote) }
                    }
                    .padding(.top, 6)
                }
                if !EditionViews.online, let openOfficial {
                    Button("打开学校电费页面", action: openOfficial).pocketSecondaryButton()
                }
            }
        }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
    }
}
