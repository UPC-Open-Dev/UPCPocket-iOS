import SwiftUI

struct PowerView: View {
    @Environment(\.openURL) private var openURL

    let model: PowerModel
    let officialURL: URL
    let initialCampus: CampusChoice
    let openOfficialPage: () -> Void

    @State private var campus: CampusChoice = .tangdaowan
    @State private var building = ""
    @State private var room = ""
    @State private var kwh = ""
    @State private var amount = ""
    @State private var price = ""
    @State private var showBuildingPicker = false
    @State private var showTools = false
    @State private var guzhenkouStudentId = ""
    @State private var guzhenkouIssue: String?

    init(
        model: PowerModel,
        officialURL: URL,
        initialCampus: CampusChoice = .tangdaowan,
        openOfficialPage: @escaping () -> Void
    ) {
        self.model = model
        self.officialURL = officialURL
        self.initialCampus = initialCampus
        self.openOfficialPage = openOfficialPage
        _campus = State(initialValue: initialCampus)
    }

    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("校区", selection: $campus) {
                            ForEach(CampusChoice.allCases) { item in
                                Text(item.name).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if campus == .tangdaowan {
                    tangdaowanContent
                } else {
                    guzhenkouContent
                }
            }
        }
        .navigationTitle("宿舍电费")
        .sheet(isPresented: $showBuildingPicker) {
            TangdaowanBuildingPickerSheet(
                buildings: model.buildings,
                busy: model.buildingsBusy,
                issue: model.buildingsIssue,
                selected: building,
                onRefresh: { Task { await model.loadBuildings(force: true) } },
                onSelect: { chosen in
                    building = chosen
                    showBuildingPicker = false
                }
            )
        }
        .task {
            await model.restore()
            if building.isEmpty {
                building = model.lastBuilding.isEmpty ? (model.entry?.building ?? "") : model.lastBuilding
            }
            if room.isEmpty {
                room = model.lastRoom.isEmpty ? (model.entry?.room ?? "") : model.lastRoom
            }
            await model.loadBuildings()
        }
        .onChange(of: initialCampus) { _, next in
            campus = next
        }
        .onChange(of: campus) { _, next in
            if next == .tangdaowan {
                guzhenkouStudentId = ""
                guzhenkouIssue = nil
            }
        }
        .onChange(of: model.entry) { _, entry in
            guard let entry else { return }
            if building.isEmpty { building = entry.building }
            if room.isEmpty { room = entry.room }
        }
        .onChange(of: amount) { _, _ in model.clearEstimate() }
        .onChange(of: price) { _, _ in model.clearEstimate() }
        .onDisappear {
            guzhenkouStudentId = ""
            guzhenkouIssue = nil
        }
    }

    @ViewBuilder
    private var tangdaowanContent: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "bolt.fill", tint: .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("唐岛湾当前电量").font(.headline)
                        Text(model.entry == nil ? "选择楼栋并填写房间号即可实时查询。" : "\(model.entry!.building) · \(model.entry!.room)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let entry = model.entry {
                        let tint: Color = entry.isQueried ? .green : .orange
                        Text(entry.isQueried ? "校方查询" : "手工记录")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(tint.opacity(0.14), in: Capsule())
                    }
                }
                if let entry = model.entry {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.kwh)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("度").font(.headline).foregroundStyle(.secondary)
                    }
                    Text("\(entry.isQueried ? "查询于" : "记录于") \(entry.recordedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("清除当前记录", role: .destructive) {
                        Task { await model.clear() }
                    }
                    .font(.subheadline)
                    .disabled(model.busy || model.queryBusy)
                }
            }
        }

        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("校方实时查询").font(.headline)
                Button {
                    showBuildingPicker = true
                    if model.buildings.isEmpty {
                        Task { await model.loadBuildings(force: true) }
                    }
                } label: {
                    HStack {
                        Text(building.isEmpty ? "选择宿舍楼栋" : building)
                            .foregroundStyle(building.isEmpty ? .secondary : .primary)
                        Spacer()
                        if model.buildingsBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.up.chevron.down")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                TextField("宿舍楼栋（也可直接输入）", text: $building)
                    .textFieldStyle(.roundedBorder)
                TextField("房间号，例如 101 或 302", text: $room)
                    .textFieldStyle(.roundedBorder)

                Button {
                    Task { await model.query(building: building, room: room) }
                } label: {
                    HStack {
                        if model.queryBusy { ProgressView().controlSize(.small) }
                        Text(model.queryBusy ? "正在查询…" : "查询实时电量")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.queryBusy || model.busy)

                if let buildingsIssue = model.buildingsIssue {
                    HStack {
                        Text("楼栋列表：\(buildingsIssue)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("刷新楼栋") {
                            Task { await model.loadBuildings(force: true) }
                        }
                        .font(.caption)
                    }
                }

                if let queryIssue = model.queryIssue {
                    Text(queryIssue)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
        }

        if !model.candidates.isEmpty {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("请选择具体房间").font(.headline)
                    ForEach(model.candidates) { candidate in
                        Button {
                            building = candidate.building
                            room = candidate.room
                            Task { await model.query(building: candidate.building, room: candidate.room) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(candidate.building) · \(candidate.room)").font(.subheadline.weight(.medium))
                                    Text("编号 \(candidate.systemNo)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle").foregroundStyle(.blue)
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        PocketCard {
            DisclosureGroup("手工记录、充值估算与官方入口", isExpanded: $showTools) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("手工保存").font(.subheadline.weight(.semibold))
                        TextField("楼号", text: $building).textFieldStyle(.roundedBorder)
                        TextField("房间号", text: $room).textFieldStyle(.roundedBorder)
                        TextField("剩余电量（度）", text: $kwh).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("保存手工记录") {
                            Task { await model.save(building: building, room: room, kwh: kwh) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.busy || model.queryBusy)
                        if let issue = model.issue {
                            Text(issue).foregroundStyle(.red).font(.subheadline)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("充值电量估算").font(.subheadline.weight(.semibold))
                        Text("输入校方页面显示的单价与拟充值金额，仅供估算。")
                            .font(.caption).foregroundStyle(.secondary)
                        TextField("拟充值金额（元）", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        TextField("每度单价（元）", text: $price).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("计算估算电量") { model.calculate(amount: amount, price: price) }
                            .buttonStyle(.bordered)
                        if let estimate = model.estimate { Text("约 \(estimate) 度") }
                        if let issue = model.estimateIssue { Text(issue).foregroundStyle(.red).font(.subheadline) }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("学校官方查询页").font(.subheadline.weight(.semibold))
                        Text("也可打开校方网页核对，或分享到微信查询与充值。")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button("打开学校页面", action: openOfficialPage)
                                .buttonStyle(.bordered)
                            ShareLink(item: officialURL) {
                                Label("分享入口", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.top, 10)
            }
            .font(.headline)
        }
    }

    @ViewBuilder
    private var guzhenkouContent: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "bolt", tint: .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("古镇口西区本科生电费").font(.headline)
                        Text("按学号跳转到学校缴费与查询页").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text("仅供本人使用。学校页面使用 HTTP，学号会明文传输，并可被浏览器看到。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("请输入本人学号（本页不保存）", text: $guzhenkouStudentId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: guzhenkouStudentId) { _, _ in guzhenkouIssue = nil }

                if let guzhenkouIssue {
                    Text(guzhenkouIssue)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }

                Button {
                    guard let url = model.guzhenkouURL(studentId: guzhenkouStudentId) else {
                        guzhenkouIssue = "请输入完整学号（字母和数字，2–32 位）。"
                        return
                    }
                    guzhenkouIssue = nil
                    openURL(url)
                } label: {
                    Label("在 Safari 打开", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct TangdaowanBuildingPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let buildings: [String]
    let busy: Bool
    let issue: String?
    let selected: String
    let onRefresh: () -> Void
    let onSelect: (String) -> Void

    @State private var searchText = ""

    private var filtered: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return buildings }
        return buildings.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                if busy && buildings.isEmpty {
                    HStack {
                        ProgressView()
                        Text("正在读取楼栋列表…").foregroundStyle(.secondary)
                    }
                } else if let issue, buildings.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(issue).foregroundStyle(.secondary)
                        Button("重试", action: onRefresh)
                    }
                } else {
                    ForEach(filtered, id: \.self) { name in
                        Button {
                            onSelect(name)
                        } label: {
                            HStack {
                                Text(name).foregroundStyle(.primary)
                                Spacer()
                                if name == selected {
                                    Image(systemName: "checkmark").foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索楼栋名称")
            .navigationTitle("选择宿舍楼栋")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(busy)
                    .accessibilityLabel("刷新楼栋")
                }
            }
        }
    }
}

