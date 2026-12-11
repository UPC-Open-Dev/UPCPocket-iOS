import Charts
import SwiftUI

struct PowerReadingCard: View {
    let title: String
    let reading: PowerEntry?
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: selected ? "checkmark.circle.fill" : "bolt")
                .font(.subheadline.weight(.semibold))
            Text(reading.map { "\($0.kwh) 度" } ?? "暂无读数")
                .font(.headline.monospacedDigit())
            if let reading {
                Text("\(TangdaowanMeter.displayBuilding(reading.building)) · \(reading.room)")
                    .font(.caption)
                Text(reading.recordedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .background(selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

struct TangdaowanPowerView: View {
    private struct Draft {
        var building = ""
        var room = ""
        var kwh = ""
    }

    let model: PowerModel
    var openOfficial: (() -> Void)?
    @State private var meter = TangdaowanMeter.room
    @State private var draft = Draft()
    @State private var savedDrafts: [TangdaowanMeter: Draft] = [:]
    @State private var amount = ""
    @State private var price = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(TangdaowanMeter.allCases) { choice in
                    Button { selectMeter(choice) } label: {
                        PowerReadingCard(title: choice.title, reading: model.meters.latest(choice), selected: choice == meter)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("power.meter.\(choice.rawValue)")
                    .accessibilityAddTraits(choice == meter ? .isSelected : [])
                }
            }
            editor
            history
            tools
        }
        .onChange(of: model.hasRestored, initial: true) { _, restored in
            guard restored, draft.building.isEmpty, draft.room.isEmpty, savedDrafts.isEmpty else { return }
            meter = TangdaowanMeter.kind(of: model.entry?.building ?? model.lastBuilding)
            draft = draftFor(meter)
        }
        .task {
            await model.restore()
            if EditionViews.online {
                await model.loadBuildings()
                fillPairIfNeeded(from: savedDrafts[other] ?? draftFor(other))
            }
        }
    }

    private var other: TangdaowanMeter { meter == .room ? .airConditioner : .room }

    private func draftFor(_ kind: TangdaowanMeter) -> Draft {
        if let reading = model.meters.latest(kind) {
            return Draft(building: reading.building, room: reading.room, kwh: reading.kwh)
        }
        if TangdaowanMeter.kind(of: model.lastBuilding) == kind {
            return Draft(building: model.lastBuilding, room: model.lastRoom)
        }
        return Draft()
    }

    private func selectMeter(_ next: TangdaowanMeter) {
        savedDrafts[meter] = draft
        let source = draft
        meter = next
        let existing = savedDrafts[next] ?? draftFor(next)
        draft = existing.building.isEmpty && existing.room.isEmpty ? draftFor(next) : existing
        fillPairIfNeeded(from: source)
    }

    private func fillPairIfNeeded(from source: Draft) {
        let cached = model.meters.knownBuildings
        let catalog = model.buildings.isEmpty ? cached : model.buildings
        guard draft.building.isEmpty, draft.room.isEmpty,
              let match = meter.pairedBuilding(from: source.building,
                                               candidates: catalog.isEmpty ? TangdaowanMeter.offlinePairBuildings : catalog) else { return }
        draft.building = match
        draft.room = source.room
    }

    private var editor: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 9) {
                Text(meter.title).font(.headline)
                if EditionViews.online {
                    let buildings = model.buildings.filter { TangdaowanMeter.kind(of: $0) == meter }
                    Menu("选择宿舍楼栋", systemImage: "building") {
                        ForEach(buildings, id: \.self) { building in
                            Button(building) { draft.building = building }
                        }
                        Button("刷新楼栋") { Task { await model.loadBuildings(force: true) } }
                    }
                    if model.buildingsBusy { ProgressView("读取楼栋").font(.caption) }
                    if let problem = model.buildingsIssue { Text(problem).font(.footnote) }
                }
                TextField("楼栋", text: $draft.building).textFieldStyle(.roundedBorder)
                TextField("房间", text: $draft.room).textFieldStyle(.roundedBorder)
                if EditionViews.online {
                    Button(model.queryBusy ? "正在查询…" : "查询实时电量") {
                        Task { await model.query(building: draft.building, room: draft.room) }
                    }
                    .pocketPrimaryButton()
                    .disabled(model.busy || model.queryBusy || draft.building.isEmpty || draft.room.isEmpty)
                    if let problem = model.queryIssue { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(model.candidates.filter { TangdaowanMeter.kind(of: $0.building) == meter }) { candidate in
                        Button("\(candidate.building) · \(candidate.room)") {
                            draft.building = candidate.building
                            draft.room = candidate.room
                            Task { await model.query(building: candidate.building, room: candidate.room) }
                        }
                        .pocketSecondaryButton()
                    }
                }
                TextField("电量（度）", text: $draft.kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                Button("保存手工记录") {
                    let input = draft
                    let startedOn = meter
                    let kind = TangdaowanMeter.kind(of: input.building)
                    Task {
                        await model.save(building: input.building, room: input.room, kwh: input.kwh)
                        guard model.issue == nil, startedOn == meter, kind != meter else { return }
                        selectMeter(kind)
                        draft = input
                        savedDrafts[kind] = input
                    }
                }
                .pocketSecondaryButton()
                .disabled(model.busy || model.queryBusy)
                if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.footnote) }
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        let selected = model.meters.latest(meter)
        let points = model.meters.series(for: selected)
        if selected != nil || model.meters.issue != nil {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("剩余电量趋势").font(.headline)
                    if let issue = model.meters.issue { Text(issue).font(.footnote).foregroundStyle(.red) }
                    if !points.isEmpty {
                        Chart(points, id: \.recordedAt) { point in
                            if let kwh = Double(point.kwh), kwh.isFinite {
                                LineMark(x: .value("记录日期", point.recordedAt), y: .value("剩余电量", kwh))
                                PointMark(x: .value("记录日期", point.recordedAt), y: .value("剩余电量", kwh))
                            }
                        }
                        .frame(height: 145)
                        .accessibilityLabel("历次剩余电量，\(points.count) 条记录")
                    }
                    if selected != nil {
                        Button("清除本表记录", role: .destructive) { Task { await model.clear(meter: meter) } }
                            .disabled(model.busy || model.queryBusy)
                    }
                }
            }
        }
    }

    private var tools: some View {
        PocketCard {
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
            if let openOfficial {
                Button("打开学校电费页面", action: openOfficial).pocketSecondaryButton().padding(.top, 8)
            }
        }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
    }
}
