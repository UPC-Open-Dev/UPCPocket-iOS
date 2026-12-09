import SwiftUI

struct PowerView: View {
    let model: PowerModel
    let initialCampus: CampusChoice

    @State private var campus: CampusChoice
    @State private var building = ""
    @State private var room = ""
    @State private var kwh = ""
    @State private var amount = ""
    @State private var price = ""

    init(model: PowerModel, initialCampus: CampusChoice = .tangdaowan) {
        self.model = model
        self.initialCampus = initialCampus
        _campus = State(initialValue: initialCampus)
    }

    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("校区", selection: $campus) {
                    ForEach(CampusChoice.allCases) { item in
                        Text(item.name).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                ClosedSourceNotice()
                if campus == .tangdaowan {
                    if let entry = model.entry {
                        PocketCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("本机电量记录").font(.headline)
                                LabeledContent("\(entry.building) · \(entry.room)", value: "\(entry.kwh) 度")
                                Text(entry.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("清除当前记录", role: .destructive) {
                                    Task { await model.clear() }
                                }
                                .disabled(model.busy)
                            }
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("手工记录").font(.headline)
                            TextField("楼栋", text: $building).textFieldStyle(.roundedBorder)
                            TextField("房间", text: $room).textFieldStyle(.roundedBorder)
                            TextField("电量（度）", text: $kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            Button("保存手工记录") {
                                Task { await model.save(building: building, room: room, kwh: kwh) }
                            }
                            .pocketPrimaryButton()
                            .disabled(model.busy)
                            if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("充值电量估算").font(.headline)
                            TextField("拟充值金额（元）", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("每度单价（元）", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            Button("计算估算电量") { model.calculate(amount: amount, price: price) }
                                .pocketSecondaryButton()
                            if let estimate = model.estimate { Text("约 \(estimate) 度") }
                            if let issue = model.estimateIssue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                        }
                    }
                }
            }
        }
        .navigationTitle("宿舍电量")
        .task {
            await model.restore()
            if building.isEmpty { building = model.lastBuilding.isEmpty ? (model.entry?.building ?? "") : model.lastBuilding }
            if room.isEmpty { room = model.lastRoom.isEmpty ? (model.entry?.room ?? "") : model.lastRoom }
            if kwh.isEmpty { kwh = model.entry?.kwh ?? "" }
        }
        .onChange(of: initialCampus) { _, next in campus = next }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
    }
}
