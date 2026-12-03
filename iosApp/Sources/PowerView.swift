import SwiftUI

struct PowerView: View {
    let model: PowerModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingPortal = false
    @State private var building = ""
    @State private var room = ""
    @State private var kwh = ""
    @State private var amount = ""
    @State private var price = ""

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("唐岛湾剩余电量").font(.headline)
                        Text("在校方页面完成本人授权并查询。查到数值后可手工记录。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("在 App 内查询") { showingPortal = true }
                            .buttonStyle(.borderedProminent)
                        ShareLink(item: PowerPortal.entry) {
                            Label("分享校方 HTTPS 入口", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("手工记录").font(.headline)
                        Text("记录仅保存在此设备的钥匙串。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        TextField("楼号", text: $building)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                        TextField("房间号", text: $room)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("剩余电量（度）", text: $kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("保存记录") { Task { await model.save(building: building, room: room, kwh: kwh) } }
                            .buttonStyle(.bordered).disabled(model.busy)
                        if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("充值电量估算").font(.headline)
                        Text("输入校方页面显示的单价与拟充值金额，仅供估算，实际以校方为准。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        TextField("拟充值金额（元）", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        TextField("每度单价（元）", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("计算估算电量") { model.calculate(amount: amount, price: price) }.buttonStyle(.bordered)
                        if let estimate = model.estimate { Text("约 \(estimate) 度") }
                        if let issue = model.estimateIssue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("本机记录").font(.headline)
                        if let entry = model.entry {
                            Text(model.summary)
                            Text("记录于 \(entry.recordedAt.formatted(date: .abbreviated, time: .shortened))；电量不会自动更新。")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else if model.issue == nil {
                            Text("尚无记录，请先查询并手工保存。").foregroundStyle(.secondary)
                        }
                        if model.entry != nil || model.issue != nil {
                            Button("清除记录", role: .destructive) {
                                Task {
                                    await model.clear()
                                    if model.issue == nil {
                                        building = ""
                                        room = ""
                                        kwh = ""
                                    }
                                }
                            }
                            .disabled(model.busy)
                        }
                    }
                }
            }
        }
        .navigationTitle("电费")
        .sheet(isPresented: $showingPortal) { PowerPortalView() }
        .overlay {
            if scenePhase != .active { Rectangle().fill(.background).ignoresSafeArea() }
        }
        .privacySensitive()
        .task { await model.restore() }
        .onChange(of: model.entry, initial: true) { _, entry in
            guard let entry else { return }
            if building.isEmpty { building = entry.building }
            if room.isEmpty { room = entry.room }
        }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
    }
}
