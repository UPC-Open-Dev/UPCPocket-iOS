import SwiftUI

struct LibraryView: View {
    let model: LibraryModel
    @State private var mode: Mode = .book
    @State private var seatMode: SeatMode = .number
    @State private var search = ""
    @State private var showLogin = false
    @State private var showSignOut = false
    @State private var confirmation: LibraryWrite?

    private enum Mode: String, CaseIterable {
        case book = "选座预约"
        case reservations = "我的预约"
    }

    private enum SeatMode: String, CaseIterable {
        case number = "按座号"
        case layout = "按布局"
    }

    var body: some View {
        Group {
            if !model.enabled {
                ContentUnavailableView("图书馆座位预约", systemImage: "books.vertical",
                                       description: Text("此版本尚未开放校园图书馆预约。"))
            } else if model.user == nil {
                signIn
            } else {
                content
            }
        }
        .navigationTitle("图书馆座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.user != nil || model.rememberedAccount != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right") { showSignOut = true }
                        .disabled(model.isWriting || model.isSigningIn)
                }
            }
        }
        .task { await model.restore() }
        .task(id: model.user?.id) {
            guard model.user != nil else { return }
            if model.filters == nil { await model.loadFilters() }
            if mode == .reservations { await model.refreshReservations() }
        }
        .task(id: mode) {
            if mode == .reservations { await model.refreshReservations() }
        }
        .sheet(isPresented: $showLogin) { LibraryLoginView(model: model) }
        .confirmationDialog("退出图书馆登录？", isPresented: $showSignOut, titleVisibility: .visible) {
            Button("退出并清除本机登录", role: .destructive) { model.signOut() }
            Button("取消", role: .cancel) {}
        }
        .alert(confirmationTitle, isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            switch action {
            case .reserve:
                Button("确认预约") { submit(action) }
            case .cancel:
                Button("确认取消预约", role: .destructive) { submit(action) }
            }
            Button("返回", role: .cancel) {}
        } message: { action in
            Text(action.summary)
        }
    }

    private var signIn: some View {
        PageScroll(maxWidth: 600) {
            VStack(alignment: .leading, spacing: 14) {
                StatePanel(title: "唐岛湾图书馆", detail: "登录后可选座、预约和管理本人预约。", icon: "books.vertical")
                if model.isSigningIn {
                    ProgressView("正在验证本机保存的登录")
                } else {
                    if let account = model.rememberedAccount { Text("本机账号：\(account.username)").font(.subheadline) }
                    if let error = model.error { Text(error).font(.subheadline).foregroundStyle(.secondary) }
                    Button("校园登录", systemImage: "person.crop.circle") { showLogin = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var content: some View {
        List {
            Section {
                Picker("图书馆", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let user = model.user { LabeledContent("当前登录", value: user.name) }
            }
            if model.isWriting { Section { ProgressView("正在处理预约") } }
            if let message = model.feedback { Section { Text(message) } }
            switch mode {
            case .book: bookingSections
            case .reservations:
                reservationSection
                historySection
            }
        }
        .refreshable {
            if mode == .reservations {
                await model.refreshReservations()
            } else if let room = model.room {
                await model.selectRoom(room)
            } else {
                await model.loadFilters()
            }
        }
    }

    @ViewBuilder
    private var bookingSections: some View {
        Section("馆区与房间") {
            if let filters = model.filters {
                Picker("馆区", selection: Binding(
                    get: { model.building?.id ?? "" },
                    set: { id in Task { await model.selectBuilding(id) } }
                )) {
                    ForEach(filters.buildings) { Text($0.name).tag($0.id) }
                }
                Picker("预约日期", selection: Binding(
                    get: { model.date ?? "" },
                    set: { date in Task { await model.selectDate(date) } }
                )) {
                    ForEach(filters.dates, id: \.self) { Text($0).tag($0) }
                }
                if let rooms = model.rooms, !rooms.isEmpty {
                    Picker("房间", selection: Binding(
                        get: { model.room?.id ?? "" },
                        set: { id in if let room = rooms.first(where: { $0.id == id }) { Task { await model.selectRoom(room) } } }
                    )) {
                        Text("请选择").tag("")
                        ForEach(rooms) { room in
                            Text(room.floor.map { "\($0) 层 · \(room.name)" } ?? room.name).tag(room.id)
                        }
                    }
                } else if model.rooms?.isEmpty == true {
                    Text("该馆区当天没有可选房间。").foregroundStyle(.secondary)
                }
            }
            if let error = model.error {
                Text(error).foregroundStyle(.secondary)
                Button("重试") { Task { await retrySelection() } }
            }
            if model.isLoading { ProgressView("正在读取学校数据") }
        }
        .disabled(model.isWriting)
        if let layout = model.layout {
            Section("选座") {
                Picker("选座方式", selection: $seatMode) {
                    ForEach(SeatMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if seatMode == .number {
                    TextField("搜索座位号", text: $search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    let matches = matchingSeats(layout.seats)
                    if matches.isEmpty { Text("没有匹配的座位。").foregroundStyle(.secondary) }
                    ForEach(matches) { seat in
                        Button { select(seat) } label: {
                            LabeledContent(seat.name, value: seat.id == model.seat?.id ? "已选" : seat.statusLabel)
                        }
                        .disabled(!seat.selectable)
                    }
                } else {
                    LibrarySeatMap(layout: layout, selected: model.seat, select: select)
                }
            }
            .disabled(model.isWriting)
        }
        if let seat = model.seat {
            Section("预约时段") {
                LabeledContent("已选座位", value: seat.name)
                if model.startTimes.isEmpty && !model.isLoading { Text("学校暂无可选开始时间。").foregroundStyle(.secondary) }
                timeMenu("开始时间", selection: model.start, options: model.startTimes) { time in
                    Task { await model.chooseStart(time) }
                }
                if model.start != nil {
                    if model.endTimes.isEmpty && !model.isLoading { Text("学校暂无可选结束时间。").foregroundStyle(.secondary) }
                    timeMenu("结束时间", selection: model.end, options: model.endTimes) { model.chooseEnd($0) }
                }
                Button("确认预约…", systemImage: "calendar.badge.plus") {
                    if let booking = model.booking { confirmation = .reserve(booking) }
                }
                .disabled(model.booking == nil || model.isLoading || model.isWriting)
            }
            .disabled(model.isWriting)
        }
    }

    private var reservationSection: some View {
        Section("当前预约") {
            if model.isLoadingReservations { ProgressView("正在读取我的预约") }
            if let error = model.reservationError { Text(error).foregroundStyle(.secondary) }
            if let list = model.reservations {
                if list.isEmpty { Text("暂无当前预约。").foregroundStyle(.secondary) }
                ForEach(list) { reservation in
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(reservation.location, value: reservation.statusLabel)
                        Text("\(reservation.date) · \(reservation.begin)–\(reservation.end)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if reservation.cancellable {
                            Button("取消预约…", role: .destructive) { confirmation = .cancel(reservation) }
                                .disabled(model.isWriting)
                        }
                    }
                }
            }
            Button("刷新我的预约", systemImage: "arrow.clockwise") {
                Task { await model.refreshReservations() }
            }
            .disabled(model.isLoadingReservations || model.isWriting)
        }
    }

    private var historySection: some View {
        Section("历史预约") {
            if let items = model.history {
                if items.isEmpty { Text("暂无历史预约。").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.location, value: item.statusLabel)
                        Text("\(item.date) · \(item.begin)–\(item.end)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let error = model.historyError { Text(error).foregroundStyle(.secondary) }
            if model.isLoadingHistory {
                ProgressView("正在读取历史预约")
            } else if model.canLoadMoreHistory {
                Button(model.history == nil ? "查看历史预约" : "加载更多") {
                    Task { await model.loadHistory() }
                }
                .disabled(model.isWriting)
            }
        }
    }

    private var confirmationTitle: String {
        if case .cancel = confirmation { return "取消这笔预约？" }
        return "提交座位预约？"
    }

    private func submit(_ action: LibraryWrite) {
        Task {
            await model.perform(action)
            mode = .reservations
        }
    }

    private func select(_ seat: LibrarySeat) {
        Task { await model.selectSeat(seat) }
    }

    private func matchingSeats(_ seats: [LibrarySeat]) -> [LibrarySeat] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return seats.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func retrySelection() async {
        if let seat = model.seat {
            if let start = model.start { await model.chooseStart(start) } else { await model.selectSeat(seat) }
        } else if let room = model.room {
            await model.selectRoom(room)
        } else if model.filters == nil {
            await model.loadFilters()
        } else {
            await model.loadRooms()
        }
    }

    private func timeMenu(_ label: String, selection: LibraryTime?, options: [LibraryTime],
                          select: @escaping (LibraryTime) -> Void) -> some View {
        Menu {
            ForEach(options) { option in Button(option.label) { select(option) } }
        } label: {
            LabeledContent(label, value: selection?.label ?? "请选择")
        }
        .disabled(options.isEmpty || model.isLoading)
    }
}

private struct LibrarySeatMap: View {
    let layout: LibraryLayout
    let selected: LibrarySeat?
    let select: (LibrarySeat) -> Void
    @ScaledMetric(relativeTo: .caption) private var cell = 55.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("沿横向和纵向滚动查看座位。").font(.caption).foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    ForEach(layout.seats) { seat in
                        Button { select(seat) } label: {
                            Text(seat.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.64)
                                .frame(width: cell - 4, height: cell - 4)
                                .foregroundStyle(seat.id == selected?.id ? .white : .primary)
                                .background(color(for: seat), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .disabled(!seat.selectable)
                        .accessibilityLabel("\(seat.name)，\(seat.statusLabel)")
                        .accessibilityAddTraits(seat.id == selected?.id ? .isSelected : [])
                        .position(x: (Double(seat.column) + 0.5) * cell, y: (Double(seat.row) + 0.5) * cell)
                    }
                }
                .frame(width: Double(layout.columns + 1) * cell, height: Double(layout.rows + 1) * cell)
            }
            .frame(height: min(340, Double(layout.rows + 1) * cell))
        }
    }

    private func color(for seat: LibrarySeat) -> Color {
        if seat.id == selected?.id { return PocketStyle.accent }
        return seat.selectable ? PocketStyle.accent.opacity(0.24) : Color.secondary.opacity(0.15)
    }
}
