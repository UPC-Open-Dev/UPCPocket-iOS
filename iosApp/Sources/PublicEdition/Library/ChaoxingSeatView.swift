import SwiftUI

struct ChaoxingSeatMapGeometry {
    static func rotatedBoundingBox(for place: ChaoxingSeatPlace) -> CGRect {
        let cx = place.x + place.width / 2
        let cy = place.y + place.height / 2
        let radians = place.rotate * .pi / 180
        let cosA = cos(radians)
        let sinA = sin(radians)
        let hw = place.width / 2
        let hh = place.height / 2
        let corners = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)]
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for (dx, dy) in corners {
            let rx = cx + dx * cosA - dy * sinA
            let ry = cy + dx * sinA + dy * cosA
            minX = min(minX, rx)
            minY = min(minY, ry)
            maxX = max(maxX, rx)
            maxY = max(maxY, ry)
        }
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    static func bounds(for places: [ChaoxingSeatPlace]) -> CGRect? {
        var total: CGRect?
        for place in places where place.width > 0 && place.height > 0 {
            let rect = rotatedBoundingBox(for: place)
            total = total.map { $0.union(rect) } ?? rect
        }
        return total
    }

    static func hitTest(
        viewPoint: CGPoint,
        places: [ChaoxingSeatPlace],
        bounds: CGRect,
        viewportSize: CGSize,
        zoom: CGFloat,
        pan: CGSize,
        padding: CGFloat = 12
    ) -> ChaoxingSeatPlace? {
        guard viewportSize.width > padding * 2,
              viewportSize.height > padding * 2,
              bounds.width > 0,
              bounds.height > 0 else { return nil }
        let baseScale = min(
            (viewportSize.width - padding * 2) / bounds.width,
            (viewportSize.height - padding * 2) / bounds.height
        )
        let scale = max(baseScale * zoom, 0.001)
        let centerX = viewportSize.width / 2 + pan.width
        let centerY = viewportSize.height / 2 + pan.height
        let contentX = Double((viewPoint.x - centerX) / scale) + Double(bounds.midX)
        let contentY = Double((viewPoint.y - centerY) / scale) + Double(bounds.midY)

        for place in places.reversed() {
            let cx = place.x + place.width / 2
            let cy = place.y + place.height / 2
            let dx = contentX - cx
            let dy = contentY - cy
            let radians = -place.rotate * .pi / 180
            let lx = dx * cos(radians) - dy * sin(radians)
            let ly = dx * sin(radians) + dy * cos(radians)
            if abs(lx) <= place.width / 2 && abs(ly) <= place.height / 2 {
                return place
            }
        }
        return nil
    }
}

struct ChaoxingSeatView: View {
    @Environment(SchoolAccountModel.self) private var account
    let model: ChaoxingModel
    let initialKind: ChaoxingSeatKind
    let openOfficial: (URL) -> Void

    private var detailPresented: Binding<Bool> {
        Binding(
            get: { model.detail != nil || model.detailBusy || model.detailError != nil },
            set: { presented in
                if !presented { model.closeRoom() }
            }
        )
    }

    var body: some View {
        PageScroll(maxWidth: 780) {
            VStack(alignment: .leading, spacing: 14) {
                filterCard
                if !model.hasSession {
                    loginGateCard
                } else {
                    roomsSection
                }
            }
        }
        .navigationTitle("超星座位")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.hasSession {
                    Button {
                        Task { await model.loadRooms() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.roomsBusy)
                    .accessibilityLabel("刷新区域")
                }
                Menu {
                    Button("打开学校页面", systemImage: "safari") {
                        if let url = model.officialURL { openOfficial(url) }
                    }
                    if model.hasSession {
                        Button("退出超星登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            model.signOut()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .navigationDestination(isPresented: detailPresented) {
            ChaoxingRoomDetailView(model: model, openOfficial: openOfficial)
        }
        .sheet(isPresented: Bindable(model).webLoginPresented) {
            ChaoxingLoginSheet(
                entryURL: model.officialURL,
                initialIssue: model.webLoginInitialIssue,
                onComplete: { cookieHeader in
                    await model.completeWebLogin(cookieHeader: cookieHeader, account: account)
                },
                onCancel: {
                    model.dismissWebLogin()
                }
            )
        }
        .onAppear {
            model.handleAccountRevisionChange(account.revision)
            model.open(initialKind: initialKind)
        }
        .onChange(of: account.revision) { _, revision in
            model.handleAccountRevisionChange(revision)
        }
        .onChange(of: account.isChanging) { _, changing in
            if changing { model.signOut() }
        }
    }

    private var filterCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "chair.lounge", tint: .blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.kind.campusLabel).font(.headline)
                        Text("预约仅在本地登录成功后发起，结果可点击“学校页面”核对。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("馆区", selection: Binding(
                    get: { model.kind },
                    set: { model.selectKind($0) }
                )) {
                    ForEach(ChaoxingSeatKind.allCases) { kind in
                        Text(kind.campusLabel).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.roomsBusy || model.reserving)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("预约日期")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        ForEach(Array(model.dates.enumerated()), id: \.element) { index, date in
                            let prefix = index == 0 ? "今天" : "明天"
                            let selected = model.selectedDate == date
                            PocketChip(title: "\(prefix) \(ChaoxingSeatTimes.shortDate(date))", selected: selected) {
                                model.selectDate(date)
                            }
                            .disabled(model.roomsBusy)
                        }
                    }
                    .pocketGlassGroup()
                }
                .pocketHorizontalScrollFade()
            }
        }
    }

    private var loginGateCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.sessionExpired ? "登录已过期，请重新登录" : "登录后查看座位与预约")
                    .font(.headline)
                Text("会校验超星返回学号与本机保存的学校账号一致；Cookie 仅保留在内存中。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if account.hasSavedAccount {
                    Button {
                        Task { await model.signInWithSavedAccount(account: account) }
                    } label: {
                        HStack {
                            if model.authBusy { ProgressView().controlSize(.small) }
                            Text(model.authBusy ? "正在登录超星…" : "用已保存账号登录")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(model.authBusy || account.isChanging)
                } else {
                    Text("尚未保存学校账号；可先前往“设置 → 学校账号”保存后再自动登录。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    if account.hasSavedAccount {
                        Button("网页登录") {
                            model.beginWebLogin(account: account)
                        }
                        .pocketSecondaryButton()
                        .disabled(model.authBusy || account.isChanging)
                    }
                    Button("打开学校页面") {
                        if let url = model.officialURL { openOfficial(url) }
                    }
                    .pocketSecondaryButton()
                }

                if let issue = model.authIssue {
                    Text(issue)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    @ViewBuilder
    private var roomsSection: some View {
        if model.roomsBusy && model.rooms.isEmpty {
            BusyPanel(title: "正在读取可预约区域")
        } else if let error = model.roomsError, model.rooms.isEmpty {
            StatePanel(title: "区域读取失败", detail: error, icon: "exclamationmark.circle", actionLabel: "重试") {
                Task { await model.loadRooms() }
            }
        } else {
            ForEach(model.rooms) { room in
                ChaoxingRoomRow(room: room, selectedDate: model.selectedDate) {
                    Task { await model.openRoom(room) }
                }
            }
        }
    }
}

private struct ChaoxingRoomRow: View {
    let room: ChaoxingSeatRoom
    let selectedDate: String
    let onOpen: () -> Void

    var body: some View {
        let free = room.usedCount.map { max(0, room.capacity - $0) }
        let statusText = free.map { $0 == 0 ? "无余座" : "余 \($0) 座" } ?? "待查询"
        let availability = ChaoxingSeatTimes.availability(room: room, selectedDate: selectedDate)
        Button(action: onOpen) {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(room.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("\(ChaoxingSeatTimes.formatMinute(room.startMinute))–\(ChaoxingSeatTimes.formatMinute(room.endMinute)) · 共 \(room.capacity) 座")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 4) {
                            Text(statusText)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    (free == 0 ? Color.red : (free == nil ? Color.secondary : Color.blue)).opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(free == 0 ? .red : (free == nil ? .secondary : .blue))
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let availability {
                        Text(availability)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if let free, room.capacity > 0 {
                        ProgressView(value: Double(free), total: Double(room.capacity))
                            .tint(free == 0 ? .red : .blue)
                    }
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ChaoxingRoomDetailView: View {
    let model: ChaoxingModel
    let openOfficial: (URL) -> Void

    @Environment(\.toastCenter) private var toastCenter
    @State private var hiddenSeats = LibraryHiddenSeatsStore.shared
    @State private var availableOnly = false
    @State private var showHiddenSheet = false
    @State private var showSeatMap = false
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var confirmPresented = false

    var body: some View {
        PageScroll(maxWidth: 880) {
            VStack(alignment: .leading, spacing: 14) {
                if model.detailBusy && model.detail == nil {
                    BusyPanel(title: "正在读取区域与座位图")
                } else if let error = model.detailError, model.detail == nil {
                    StatePanel(title: "座位图读取失败", detail: error, icon: "exclamationmark.triangle")
                } else if let detail = model.detail {
                    detailBody(detail)
                }
            }
        }
        .navigationTitle(model.detail?.name ?? "区域座位")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.searchSeats() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.querying || model.reserving)
                .accessibilityLabel("刷新占用状态")

                Button {
                    if let url = model.officialURL { openOfficial(url) }
                } label: {
                    Image(systemName: "safari")
                }
                .accessibilityLabel("学校页面")
            }
        }
        .alert("确认预约", isPresented: $confirmPresented) {
            Button("确认预约") {
                Task { await model.reserveSelected() }
            }
            .disabled(!model.canConfirm())
            Button("取消", role: .cancel) {}
        } message: {
            if let detail = model.detail,
               let seat = model.selectedSeat,
               let start = model.selectedStart,
               let end = model.selectedEnd {
                Text("\(model.kind.campusLabel) · \(detail.name) · \(seat) 号\n\(model.selectedDate) · \(ChaoxingSeatTimes.formatMinute(start))–\(ChaoxingSeatTimes.formatMinute(end))\n提交后占用座位；结果未知时请先核对学校记录。")
            }
        }
        .onChange(of: model.queryGeneration) { _, _ in confirmPresented = false }
        .onChange(of: model.selectedSeat) { _, _ in confirmPresented = false }
        .sheet(isPresented: $showHiddenSheet) {
            if let detail = model.detail {
                LibraryHiddenSeatsSheet(
                    store: hiddenSeats,
                    system: model.kind.hiddenSystem,
                    buildingID: model.kind.hiddenBuilding,
                    roomID: String(detail.roomId),
                    roomTitle: detail.name
                )
            }
        }
    }

    @ViewBuilder
    private func detailBody(_ detail: ChaoxingSeatRoomDetail) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Picker("选座方式", selection: Binding(
                    get: { model.seatMode },
                    set: { model.setSeatMode($0) }
                )) {
                    ForEach(ChaoxingModel.SeatMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.reserving)

                timeSection(detail)
            }
        }

        if let reason = model.timeUnavailableReason {
            StatePanel(title: "暂无可选时段", detail: reason, icon: "clock.badge.exclamationmark")
        }

        if detail.needVerify {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("该馆当前要求安全验证", systemImage: "exclamationmark.shield.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text("学校要求：\(detail.verifyReason)。可在这里查看座位与时段；提交预约请到学校页面完成安全验证，本应用不会绕过验证。")
                        .font(.subheadline)
                    Button("去学校页面完成预约") {
                        if let url = model.officialURL { openOfficial(url) }
                    }
                    .pocketSecondaryButton()
                    .disabled(model.officialURL == nil)
                }
            }
        } else if !detail.guardKnown {
            PocketCard {
                Label("未能预判是否需要安全验证；点“确认预约”时仍会校验，不会绕过验证。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if let pending = model.currentPendingUnknown {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("提交结果未知", systemImage: "info.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text("\(pending.roomName) · \(pending.seatNum) 号（\(ChaoxingSeatTimes.formatMinute(pending.startMinute))–\(ChaoxingSeatTimes.formatMinute(pending.endMinute))）：\(pending.message)")
                        .font(.subheadline)
                    HStack(spacing: 10) {
                        Button("前往学校页面核对记录") {
                            if let url = model.officialURL { openOfficial(url) }
                        }
                        .pocketPrimaryButton()

                        Button("已核对，解除锁定") {
                            model.confirmCheckedOfficialRecord()
                        }
                        .pocketSecondaryButton()
                    }
                }
            }
        } else if let statusMessage = model.reservationMessage {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        model.reservationSucceeded ? "预约已提交" : "预约状态",
                        systemImage: model.reservationSucceeded ? "checkmark.circle.fill" : "info.circle.fill"
                    )
                    .font(.headline)
                    .foregroundStyle(model.reservationSucceeded ? .green : (model.interactionRequired ? .orange : .red))
                    Text(statusMessage).font(.subheadline)
                    if model.reservationSucceeded || model.interactionRequired {
                        Button(model.interactionRequired ? "前往学校页面完成验证" : "前往学校页面核对记录") {
                            if let url = model.officialURL { openOfficial(url) }
                        }
                        .pocketSecondaryButton()
                    }
                }
            }
        }

        if let detailError = model.detailError {
            StatePanel(title: "查询失败", detail: detailError, icon: "exclamationmark.circle", actionLabel: "重试") {
                Task { await model.searchSeats() }
            }
        }

        if model.seatMode == .time {
            timeModeSection(detail)
        } else {
            seatModeSection(detail)
        }

        if let seat = model.selectedSeat {
            selectedSeatCard(detail, seatNum: seat)
        }
    }

    @ViewBuilder
    private func timeSection(_ detail: ChaoxingSeatRoomDetail) -> some View {
        let starts = ChaoxingSeatTimes.startOptions(detail: detail, date: model.selectedDate)
        let ends = model.selectedStart.map {
            ChaoxingSeatTimes.endOptions(detail: detail, start: $0, date: model.selectedDate)
        } ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("开放时间 \(ChaoxingSeatTimes.formatMinute(detail.startMinute))–\(ChaoxingSeatTimes.formatMinute(detail.endMinute))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let start = model.selectedStart, let end = model.selectedEnd {
                    Text(ChaoxingSeatTimes.formatDuration(end - start))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.blue)
                }
            }
            HStack(spacing: 12) {
                Menu {
                    ForEach(starts, id: \.self) { start in
                        Button(ChaoxingSeatTimes.formatMinute(start)) {
                            model.selectStart(start)
                        }
                    }
                } label: {
                    LabeledContent("开始", value: model.selectedStart.map(ChaoxingSeatTimes.formatMinute) ?? "--")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.12), in: PocketStyle.continuous(PocketStyle.Radius.control))
                }
                .disabled(starts.isEmpty || model.reserving)

                Menu {
                    ForEach(ends, id: \.self) { end in
                        Button(ChaoxingSeatTimes.formatMinute(end)) {
                            model.selectEnd(end)
                        }
                    }
                } label: {
                    LabeledContent("结束", value: model.selectedEnd.map(ChaoxingSeatTimes.formatMinute) ?? "--")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.12), in: PocketStyle.continuous(PocketStyle.Radius.control))
                }
                .disabled(ends.isEmpty || model.reserving)
            }
            if model.seatMode == .time {
                Button {
                    Task { await model.searchSeats() }
                } label: {
                    HStack {
                        if model.querying { ProgressView().controlSize(.small) }
                        Text(model.querying ? "正在查找…" : "查找可约座位")
                    }
                    .frame(maxWidth: .infinity)
                }
                .pocketPrimaryButton()
                .disabled(!model.validInterval() || model.querying || model.reserving)
            }
        }
    }

    @ViewBuilder
    private func seatModeSection(_ detail: ChaoxingSeatRoomDetail) -> some View {
        let roomID = String(detail.roomId)
        let hiddenEntries = hiddenSeats.entries(
            system: model.kind.hiddenSystem,
            buildingID: model.kind.hiddenBuilding,
            roomID: roomID
        )
        let hiddenIDs = Set(hiddenEntries.map(\.seatID))
        let visiblePlaces = detail.places.filter { !hiddenIDs.contains($0.seatNum) }
        let disabledCount = visiblePlaces.filter { detail.disabledSeatNums.contains($0.seatNum) }.count
        let usedCount = model.usedSeatsLoaded
            ? visiblePlaces.filter { !detail.disabledSeatNums.contains($0.seatNum) && model.usedSeats.contains($0.seatNum) }.count
            : 0
        let availableCount = model.usedSeatsLoaded
            ? visiblePlaces.filter { !detail.disabledSeatNums.contains($0.seatNum) && !model.usedSeats.contains($0.seatNum) }.count
            : 0
        let selectedCount = (model.selectedSeat.map { !hiddenIDs.contains($0) } ?? false) ? 1 : 0
        let filteredPlaces = (availableOnly && model.usedSeatsLoaded)
            ? visiblePlaces.filter { !detail.disabledSeatNums.contains($0.seatNum) && !model.usedSeats.contains($0.seatNum) }
            : visiblePlaces

        if model.querying {
            ProgressView("正在同步当前时段已用座位…")
        }
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Picker("展示形式", selection: $showSeatMap) {
                    Text("座位列表").tag(false)
                    Text("布局图").tag(true)
                }
                .pickerStyle(.segmented)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        legendDot(.blue, label: model.usedSeatsLoaded ? "可选 \(availableCount)" : "可选")
                        legendDot(.red, label: model.usedSeatsLoaded ? "已用 \(usedCount)" : "占用未知")
                        legendDot(.green, label: "已选 \(selectedCount)")
                        legendDot(.gray, label: "不可约 \(disabledCount)")
                        if !hiddenEntries.isEmpty {
                            legendDot(.secondary, label: "已隐藏 \(hiddenEntries.count)")
                        }
                    }
                    .font(.caption.monospacedDigit())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        PocketChip(title: "仅看可用", selected: availableOnly, horizontalPadding: 12) {
                            availableOnly.toggle()
                        }
                        if !hiddenEntries.isEmpty {
                            PocketChip(title: "已隐藏 (\(hiddenEntries.count))", selected: false, horizontalPadding: 12) {
                                showHiddenSheet = true
                            }
                        }
                    }
                }
                if let issue = hiddenSeats.storageIssue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }

                if showSeatMap {
                    ChaoxingSeatCanvas(
                        places: visiblePlaces,
                        usedSeats: model.usedSeats,
                        usedSeatsLoaded: model.usedSeatsLoaded,
                        disabledSeats: detail.disabledSeatNums,
                        selectedSeat: model.selectedSeat,
                        selectionEnabled: model.usedSeatsLoaded && !model.querying && !model.reserving,
                        zoom: $zoom,
                        pan: $pan,
                        onSelect: { seatNum in model.selectSeat(seatNum) }
                    )
                } else if filteredPlaces.isEmpty && availableOnly && !visiblePlaces.isEmpty {
                    StatePanel(
                        title: "当前时段暂无可用座位",
                        detail: "可切换查看全部座位，或调整预约时段。",
                        icon: "tray",
                        style: .embedded,
                        actionLabel: "查看全部座位"
                    ) {
                        availableOnly = false
                    }
                } else {
                    Text("长按座位可隐藏，可在「已隐藏」中恢复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    seatListGrid(places: filteredPlaces, detail: detail)
                }
            }
        }
    }

    @ViewBuilder
    private func timeModeSection(_ detail: ChaoxingSeatRoomDetail) -> some View {
        let roomID = String(detail.roomId)
        let hiddenEntries = hiddenSeats.entries(
            system: model.kind.hiddenSystem,
            buildingID: model.kind.hiddenBuilding,
            roomID: roomID
        )
        let hiddenIDs = Set(hiddenEntries.map(\.seatID))
        let visibleCandidates = model.candidatePlaces.filter { !hiddenIDs.contains($0.seatNum) }
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                if !hiddenEntries.isEmpty {
                    HStack {
                        Spacer()
                        PocketChip(title: "已隐藏 (\(hiddenEntries.count))", selected: false, horizontalPadding: 12) {
                            showHiddenSheet = true
                        }
                    }
                }
                if model.querying {
                    BusyPanel(title: "正在查询当前时段可用座位")
                } else if !model.usedSeatsLoaded {
                    Text("选择开始和结束时间后，点击上方“查找可约座位”。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if visibleCandidates.isEmpty {
                    StatePanel(title: "当前时段暂无可约座位", detail: "可以调整开始/结束时间后重新查找。", icon: "tray")
                } else {
                    Text("共 \(visibleCandidates.count) 个可约座位（\(detail.name)）")
                        .font(.headline.monospacedDigit())
                    Text("长按座位可隐藏，可在「已隐藏」中恢复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    seatListGrid(places: visibleCandidates, detail: detail)
                }
            }
        }
    }

    private func seatListGrid(places: [ChaoxingSeatPlace], detail: ChaoxingSeatRoomDetail) -> some View {
        let sorted = LibrarySeatPresentation.sortSeats(places, name: \.seatNum, stableID: \.seatNum)
        let minWidth = LibrarySeatPresentation.minimumCellWidth(for: sorted.map(\.seatNum))
        let disabledSeats = detail.disabledSeatNums
        let roomID = String(detail.roomId)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 6)], spacing: 6) {
            ForEach(sorted) { place in
                let disabled = disabledSeats.contains(place.seatNum)
                let used = model.usedSeats.contains(place.seatNum)
                let selected = model.selectedSeat == place.seatNum
                let selectable = model.usedSeatsLoaded && !model.querying && !model.reserving && !disabled && !used
                Button {
                    model.selectSeat(place.seatNum)
                } label: {
                    HStack(spacing: 3) {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                        }
                        Text(place.seatNum)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        tileColor(selected: selected, disabled: disabled, used: used, loaded: model.usedSeatsLoaded),
                        in: shape
                    )
                    .overlay {
                        if selected {
                            shape.strokeBorder(Color.green, lineWidth: 1.5)
                        }
                    }
                    .foregroundStyle(tileTextColor(selected: selected, disabled: disabled, used: used, loaded: model.usedSeatsLoaded))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .disabled(!selectable)
                .contextMenu {
                    Button {
                        hideChaoxingSeat(place.seatNum, roomID: roomID)
                    } label: {
                        Label("隐藏此座位", systemImage: "eye.slash")
                    }
                }
                .accessibilityLabel(place.seatNum)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func hideChaoxingSeat(_ seatNum: String, roomID: String) {
        let entry = LibraryHiddenSeat(
            system: model.kind.hiddenSystem,
            buildingID: model.kind.hiddenBuilding,
            roomID: roomID,
            seatID: seatNum,
            nameSnapshot: seatNum
        )
        if hiddenSeats.hide(entry) {
            PocketHaptics.selection()
            toastCenter.showUndo("已隐藏座位 \(seatNum)", icon: "eye.slash") {
                _ = hiddenSeats.restore(
                    system: model.kind.hiddenSystem,
                    buildingID: model.kind.hiddenBuilding,
                    roomID: roomID,
                    seatID: seatNum
                )
            }
        }
    }

    private func selectedSeatCard(_ detail: ChaoxingSeatRoomDetail, seatNum: String) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("已选座位 \(seatNum) 号").font(.headline)
                    Spacer()
                    if let start = model.selectedStart, let end = model.selectedEnd {
                        Text("\(ChaoxingSeatTimes.formatMinute(start))–\(ChaoxingSeatTimes.formatMinute(end))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                }
                if model.usedTimesBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在读取该座今日已占时段…").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let error = model.usedTimesError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                } else if model.selectedSeatUsedTimes.isEmpty {
                    Text("该座今日暂无其他已占时段记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    let labels = model.selectedSeatUsedTimes.map {
                        "\(ChaoxingSeatTimes.formatMinute($0.startMinute))–\(ChaoxingSeatTimes.formatMinute($0.endMinute))"
                    }.joined(separator: "、")
                    Text("已被占用时段：\(labels)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let openOfficialOnly = model.reservationUnknown || model.reservationSucceeded || model.interactionRequired
                let verifyRequired = detail.needVerify
                Button {
                    if openOfficialOnly || verifyRequired {
                        if let url = model.officialURL { openOfficial(url) }
                    } else {
                        confirmPresented = true
                    }
                } label: {
                    HStack {
                        if model.reserving { ProgressView().controlSize(.small) }
                        Text(reserveButtonTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                .pocketPrimaryButton()
                .disabled(
                    (openOfficialOnly || verifyRequired)
                        ? (model.officialURL == nil)
                        : !model.canConfirm()
                )
                .accessibilityHint("确认并在选定时间提交超星预约")
                if !detail.hasCompleteSeats {
                    Text("该区域座位属性或数量不完整，暂不可原位提交。").font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private var reserveButtonTitle: String {
        if model.reserving { return "提交中…" }
        if model.reservationUnknown || model.reservationSucceeded { return "查看学校记录" }
        if model.interactionRequired { return "完成安全验证" }
        if model.detail?.needVerify == true { return "去学校页面完成预约" }
        return "确认预约"
    }

    private func legendDot(_ color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            PocketStyle.continuous(PocketStyle.Radius.micro).fill(color.opacity(0.85)).frame(width: 10, height: 10)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private func tileColor(selected: Bool, disabled: Bool, used: Bool, loaded: Bool) -> Color {
        if disabled || !loaded { return Color.secondary.opacity(0.18) }
        if selected { return Color.green }
        if used { return Color.red.opacity(0.16) }
        return Color.blue.opacity(0.14)
    }

    private func tileTextColor(selected: Bool, disabled: Bool, used: Bool, loaded: Bool) -> Color {
        if disabled || !loaded { return .secondary }
        if selected { return .white }
        if used { return .red }
        return .blue
    }
}

private struct ChaoxingSeatCanvas: View {
    let places: [ChaoxingSeatPlace]
    let usedSeats: Set<String>
    let usedSeatsLoaded: Bool
    let disabledSeats: Set<String>
    let selectedSeat: String?
    let selectionEnabled: Bool
    @Binding var zoom: CGFloat
    @Binding var pan: CGSize
    let onSelect: (String) -> Void

    @State private var gestureZoom: CGFloat = 1
    @State private var gesturePan: CGSize = .zero
    @State private var cachedBounds: CGRect? = nil

    private var placesFingerprint: String {
        "\(places.count)|\(places.first?.x ?? 0)|\(places.first?.y ?? 0)|\(places.last?.seatNum ?? "")"
    }

    var body: some View {
        canvasContent
            .task(id: placesFingerprint) {
                cachedBounds = ChaoxingSeatMapGeometry.bounds(for: places)
            }
    }

    @ViewBuilder
    private var canvasContent: some View {
        if let bounds = cachedBounds ?? ChaoxingSeatMapGeometry.bounds(for: places) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("双指缩放、拖动平移，轻点座位选择")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button { zoom = max(1, zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                        .accessibilityLabel("缩小")
                    Button { zoom = min(16, zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                        .accessibilityLabel("放大")
                    Button("还原") { zoom = 1; pan = .zero }
                        .font(.caption)
                }
                .pocketSecondaryButton()

                GeometryReader { proxy in
                    let viewport = proxy.size
                    let effectiveZoom = max(1, min(16, zoom * gestureZoom))
                    let effectivePan = CGSize(width: pan.width + gesturePan.width, height: pan.height + gesturePan.height)
                    let padding: CGFloat = 12
                    let baseScale = min(
                        max(1, viewport.width - padding * 2) / max(1, bounds.width),
                        max(1, viewport.height - padding * 2) / max(1, bounds.height)
                    )
                    let totalScale = baseScale * effectiveZoom

                    Canvas { context, size in
                        let center = CGPoint(x: size.width / 2 + effectivePan.width, y: size.height / 2 + effectivePan.height)
                        for place in places where place.width > 0 && place.height > 0 {
                            let cx = center.x + CGFloat(place.x + place.width / 2 - Double(bounds.midX)) * totalScale
                            let cy = center.y + CGFloat(place.y + place.height / 2 - Double(bounds.midY)) * totalScale
                            let w = max(2, CGFloat(place.width) * totalScale - 2)
                            let h = max(2, CGFloat(place.height) * totalScale - 2)
                            let margin = max(w, h)
                            guard cx >= -margin, cx <= size.width + margin,
                                  cy >= -margin, cy <= size.height + margin else { continue }

                            let isDisabled = disabledSeats.contains(place.seatNum)
                            let isUsed = usedSeats.contains(place.seatNum)
                            let isSelected = selectedSeat == place.seatNum
                            let fill: Color = {
                                if isDisabled || !usedSeatsLoaded { return .gray.opacity(0.28) }
                                if isSelected { return .green }
                                if isUsed { return .red.opacity(0.75) }
                                return .blue.opacity(0.75)
                            }()

                            var local = context
                            local.translateBy(x: cx, y: cy)
                            local.rotate(by: .degrees(place.rotate))
                            let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
                            let shape = Path(roundedRect: rect, cornerRadius: max(2, min(w, h) * 0.18))
                            local.fill(shape, with: .color(fill))

                            if min(w, h) >= 20 {
                                let label = Text(place.seatNum)
                                    .font(.system(size: min(12, max(8, min(w, h) * 0.42)), weight: .medium))
                                    .foregroundStyle(.white)
                                local.draw(label, at: .zero, anchor: .center)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in gestureZoom = value.magnification }
                            .onEnded { value in
                                zoom = max(1, min(16, zoom * value.magnification))
                                gestureZoom = 1
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { value in gesturePan = value.translation }
                            .onEnded { value in
                                let maxX = max(viewport.width * zoom * 0.5, 40)
                                let maxY = max(viewport.height * zoom * 0.5, 40)
                                pan = CGSize(
                                    width: max(-maxX, min(maxX, pan.width + value.translation.width)),
                                    height: max(-maxY, min(maxY, pan.height + value.translation.height))
                                )
                                gesturePan = .zero
                            }
                    )
                    .onTapGesture { location in
                        guard selectionEnabled else { return }
                        if let hit = ChaoxingSeatMapGeometry.hitTest(
                            viewPoint: location,
                            places: places,
                            bounds: bounds,
                            viewportSize: viewport,
                            zoom: effectiveZoom,
                            pan: effectivePan,
                            padding: padding
                        ) {
                            onSelect(hit.seatNum)
                        }
                    }
                }
                .frame(height: 360)
            }
        }
    }
}
