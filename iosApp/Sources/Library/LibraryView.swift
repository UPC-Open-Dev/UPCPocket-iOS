import SwiftUI
import UIKit

struct LibraryView: View {
    @Environment(SchoolAccountModel.self) private var account
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.appearance) private var appearance
    let model: LibraryModel
    let openOfficial: () -> Void
    @State private var mode: Mode = .book
    @State private var seatMode: SeatMode = .number
    @State private var search = ""
    @State private var onlyAvailable = false
    @State private var showHiddenSheet = false
    @State private var hiddenSeats = LibraryHiddenSeatsStore.shared
    @State private var confirmation: Confirmation?

    private struct Confirmation {
        let action: LibraryWrite
        let sessionID: UUID
    }

    private enum Mode: String, CaseIterable {
        case book = "选座预约"
        case reservations = "我的预约"
    }

    private enum SeatMode: String, CaseIterable {
        case number = "座位列表"
        case layout = "布局图"
    }

    var body: some View {
        Group {
            if model.isAuthorized {
                content
            } else {
                signIn
            }
        }
        .navigationTitle("唐岛湾图书馆")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("图书馆选项", systemImage: "ellipsis.circle") {
                Button("打开官方预约网页", action: openOfficial)
                if model.isAuthorized {
                    Button("退出本次图书馆登录", role: .destructive) { model.clear() }
                        .disabled(model.isWriting)
                }
            }
        }
        .task(id: model.sessionID) {
            guard model.isAuthorized else { return }
            if model.filters == nil { await model.loadFilters() }
            if mode == .reservations { await model.refreshReservations() }
        }
        .task(id: mode) {
            if mode == .reservations { await model.refreshReservations() }
        }
        .sheet(isPresented: Binding(get: { model.webAttempt != nil }, set: { _ in })) { webLogin }
        .onChange(of: model.isAuthorized) { _, authorized in
            if !authorized { resetSelection() }
        }
        .onChange(of: account.revision) { _, _ in model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear(); resetSelection() }
        .sheet(isPresented: $showHiddenSheet) {
            LibraryHiddenSeatsSheet(
                store: hiddenSeats,
                system: LibraryHiddenSeat.systemLibseat,
                buildingID: model.building?.id ?? "",
                roomID: model.room?.id ?? "",
                roomTitle: model.room?.name ?? "当前房间"
            )
        }
        .alert(confirmationTitle, isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { confirmation in
            switch confirmation.action {
            case .reserve:
                Button("确认预约") { submit(confirmation) }
            case .cancel:
                Button("确认取消预约", role: .destructive) { submit(confirmation) }
            }
            Button("返回", role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.action.summary)
        }
    }

    private var signIn: some View {
        PageScroll(maxWidth: 600) {
            VStack(alignment: .leading, spacing: 14) {
                StatePanel(title: "唐岛湾图书馆", detail: "登录后可选座、预约和管理本人预约。", icon: "books.vertical")
                if model.isSigningIn {
                    ProgressView("正在登录图书馆")
                } else {
                    if let error = model.error { Text(error).font(.subheadline).foregroundStyle(.secondary) }
                    Button("同步图书馆", systemImage: "person.crop.circle") { model.start(account: account) }
                        .pocketPrimaryButton()
                        .disabled(account.isChanging || model.isWriting)
                }
                Button("打开官方预约网页", action: openOfficial).pocketSecondaryButton()
            }
        }
    }

    private var webLogin: some View {
        NavigationStack {
            VStack {
                if let attempt = model.webAttempt {
                    if let error = model.webError {
                        StatePanel(title: "校方登录", detail: error, icon: "exclamationmark.circle", actionLabel: "重新打开登录页") {
                            model.reloadWeb(attempt: attempt)
                        }
                    }
                    LibraryLoginWebView(failed: { model.webFailed($0, attempt: attempt) }) { token, alreadySeatToken in
                        model.acceptWeb(token, alreadySeatToken: alreadySeatToken, attempt: attempt)
                    }.id(attempt.id)
                }
            }
            .navigationTitle("图书馆校园登录")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.clear() } } }
        }
        .interactiveDismissDisabled()
    }

    private func resetSelection() {
        confirmation = nil
        search = ""
        onlyAvailable = false
        showHiddenSheet = false
        mode = .book
        seatMode = .number
    }

    private var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var content: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                libraryList(viewportHeight: viewport.size.height)
                    .onChange(of: seatMode) { _, newMode in
                        if newMode == .layout { scroll.scrollTo("librarySeatMapRow", anchor: .center) }
                    }
                    .onChange(of: viewport.size) { _, _ in
                        if isIPad && mode == .book && seatMode == .layout {
                            scroll.scrollTo("librarySeatMapRow", anchor: .center)
                        }
                    }
            }
        }
    }

    private func libraryList(viewportHeight: CGFloat) -> some View {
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
            case .book: bookingSections(viewportHeight: viewportHeight)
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
    private func bookingSections(viewportHeight: CGFloat) -> some View {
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
            let buildingID = model.building?.id ?? ""
            let roomID = model.room?.id ?? ""
            let hiddenEntries = hiddenSeats.entries(
                system: LibraryHiddenSeat.systemLibseat,
                buildingID: buildingID,
                roomID: roomID
            )
            let hiddenIDs = Set(hiddenEntries.map(\.seatID))
            let visibleSeats = layout.seats.filter { !hiddenIDs.contains($0.id) }
            let availableCount = visibleSeats.filter(\.selectable).count
            let occupiedCount = visibleSeats.filter { ["BOOKED", "IN_USE"].contains($0.status) }.count
            let awayCount = visibleSeats.filter { $0.status == "AWAY" }.count
            let selectedCount = (model.seat.map { !hiddenIDs.contains($0.id) } ?? false) ? 1 : 0
            Section("选座") {
                Picker("选座方式", selection: $seatMode) {
                    ForEach(SeatMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                statusSummaryStrip(
                    available: availableCount,
                    occupied: occupiedCount,
                    away: awayCount,
                    selected: selectedCount,
                    hidden: hiddenEntries.count
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        PocketChip(title: "仅看可选", selected: onlyAvailable, horizontalPadding: 12) {
                            onlyAvailable.toggle()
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
                if seatMode == .number {
                    TextField("搜索座位号", text: $search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    let matches = matchingSeats(visibleSeats)
                    if matches.isEmpty {
                        if onlyAvailable && !visibleSeats.isEmpty && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("当前暂无可选座位").font(.subheadline).foregroundStyle(.secondary)
                                Button("查看全部座位") { onlyAvailable = false }
                                    .font(.subheadline.weight(.medium))
                            }
                            .padding(.vertical, 6)
                        } else {
                            Text("没有匹配的座位。").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("长按座位可隐藏，可在「已隐藏」中恢复")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let minWidth = LibrarySeatPresentation.minimumCellWidth(for: matches.map(\.name))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 6)], spacing: 6) {
                            ForEach(matches) { seat in
                                seatGridTile(seat, buildingID: buildingID, roomID: roomID)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    LibrarySeatMap(
                        layout: layout,
                        selected: model.seat,
                        hiddenIDs: hiddenIDs,
                        select: select,
                        onHideSeat: { seat in
                            hideSeat(seat, buildingID: buildingID, roomID: roomID)
                        }
                    )
                    .frame(height: max(0, viewportHeight - (isIPad ? 64 : 24)))
                    .id(model.room?.id)
                    .id("librarySeatMapRow")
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
                    if let booking = model.booking { confirm(.reserve(booking)) }
                }
                .disabled(model.booking == nil || model.isLoading || model.isWriting || model.isBookingAwaitingVerification)
                if model.isBookingAwaitingVerification {
                    Button("前往「我的预约」核对") { mode = .reservations }
                }
            }
            .disabled(model.isWriting)
        }
    }

    private var reservationSection: some View {
        Section("当前预约") {
            if model.isLoadingReservations || (model.isLoadingHistory && model.history == nil) {
                ProgressView("正在读取我的预约")
            }
            if let error = model.reservationError { Text(error).foregroundStyle(.secondary) }
            if let conflict = model.reservationConflict {
                Label(conflict, systemImage: "exclamationmark.circle")
            }
            let list = model.activeReservations
            if list.isEmpty && model.reservations != nil && model.history != nil
                && model.reservationConflict == nil && model.reservationError == nil && model.historyError == nil {
                Text("暂无进行中的预约。").foregroundStyle(.secondary)
            }
            let confirmedID = model.confirmedReservation?.id
            let ordered = list.filter { $0.id == confirmedID } + list.filter { $0.id != confirmedID }
            ForEach(ordered) { reservation in
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent(reservation.location, value: reservation.statusLabel)
                    Text("\(reservation.date) · \(reservation.begin)–\(reservation.end)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if reservation.cancellable {
                        Button("取消预约…", role: .destructive) { confirm(.cancel(reservation)) }
                            .disabled(model.isWriting)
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
            if model.isLoadingHistory && model.history == nil {
                ProgressView("正在读取预约记录")
            }
            let past = model.pastReservations
            if let history = model.history {
                if past.isEmpty {
                    Text(history.isEmpty ? "暂无预约记录。" : "暂无已结束的预约。")
                        .foregroundStyle(.secondary)
                }
                ForEach(past) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.location, value: item.statusLabel)
                        Text("\(item.date) · \(item.begin)–\(item.end)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = model.historyError { Text(error).foregroundStyle(.secondary) }
                if model.isLoadingHistory {
                    ProgressView("正在读取历史预约")
                } else if model.canLoadMoreHistory {
                    Button("加载更多") {
                        Task { await model.loadHistory() }
                    }
                    .disabled(model.isWriting)
                }
            } else {
                if let error = model.historyError {
                    Text(error).foregroundStyle(.secondary)
                    Button("重新读取预约记录") {
                        Task { await model.refreshReservations() }
                    }
                    .disabled(model.isWriting)
                }
            }
        }
    }

    private var confirmationTitle: String {
        if case .cancel = confirmation?.action { return "取消这笔预约？" }
        return "提交座位预约？"
    }

    private func confirm(_ action: LibraryWrite) {
        guard let sessionID = model.sessionID else { return }
        confirmation = Confirmation(action: action, sessionID: sessionID)
    }

    private func submit(_ confirmation: Confirmation) {
        Task {
            guard model.sessionID == confirmation.sessionID else { return }
            await model.perform(confirmation.action)
            if model.sessionID == confirmation.sessionID { mode = .reservations }
        }
    }

    private func select(_ seat: LibrarySeat) {
        Task { await model.selectSeat(seat) }
    }

    private func matchingSeats(_ seats: [LibrarySeat]) -> [LibrarySeat] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = seats.filter { seat in
            (!onlyAvailable || seat.selectable) &&
            (query.isEmpty || seat.name.localizedStandardContains(query))
        }
        return LibrarySeatPresentation.sortSeats(filtered, name: \.name, stableID: \.id)
    }

    private func hideSeat(_ seat: LibrarySeat, buildingID: String, roomID: String) {
        let entry = LibraryHiddenSeat(
            system: LibraryHiddenSeat.systemLibseat,
            buildingID: buildingID,
            roomID: roomID,
            seatID: seat.id,
            nameSnapshot: seat.name
        )
        if hiddenSeats.hide(entry) {
            PocketHaptics.selection()
            toastCenter.showUndo("已隐藏座位 \(seat.name)", icon: "eye.slash") {
                _ = hiddenSeats.restore(
                    system: LibraryHiddenSeat.systemLibseat,
                    buildingID: buildingID,
                    roomID: roomID,
                    seatID: seat.id
                )
            }
        }
    }

    private func statusSummaryStrip(available: Int, occupied: Int, away: Int, selected: Int, hidden: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                legendChip(color: appearance.resolvedAccentColor, text: "可选 \(available)")
                legendChip(color: .red, text: "已约 \(occupied)")
                legendChip(color: .orange, text: "暂离 \(away)")
                if selected > 0 {
                    legendChip(color: appearance.resolvedAccentColor, solid: true, text: "已选 \(selected)")
                }
                if hidden > 0 {
                    legendChip(color: .secondary, text: "已隐藏 \(hidden)")
                }
            }
            .font(.caption.monospacedDigit())
        }
    }

    private func legendChip(color: Color, solid: Bool = false, text: String) -> some View {
        HStack(spacing: 4) {
            PocketStyle.continuous(PocketStyle.Radius.micro)
                .fill(solid ? color : color.opacity(0.45))
                .frame(width: 9, height: 9)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func seatGridTile(_ seat: LibrarySeat, buildingID: String, roomID: String) -> some View {
        let isSelected = seat.id == model.seat?.id
        let accent = appearance.resolvedAccentColor
        let fill: Color = {
            if isSelected { return accent }
            if seat.selectable { return accent.opacity(0.14) }
            if seat.status == "AWAY" { return Color.orange.opacity(0.16) }
            if ["BOOKED", "IN_USE"].contains(seat.status) { return Color.red.opacity(0.14) }
            return Color.secondary.opacity(0.16)
        }()
        let foreground: Color = {
            if isSelected { return .white }
            if seat.selectable { return accent }
            if seat.status == "AWAY" { return .orange }
            if ["BOOKED", "IN_USE"].contains(seat.status) { return .red }
            return .secondary
        }()
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            select(seat)
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(seat.name)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Text(isSelected ? "已选" : seat.statusLabel)
                    .font(.system(size: 10, weight: .medium))
                    .opacity(isSelected ? 0.92 : 0.8)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(fill, in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(accent, lineWidth: 1.5)
                }
            }
            .foregroundStyle(foreground)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!seat.selectable)
        .contextMenu {
            Button {
                hideSeat(seat, buildingID: buildingID, roomID: roomID)
            } label: {
                Label("隐藏此座位", systemImage: "eye.slash")
            }
        }
        .accessibilityLabel(seat.name)
        .accessibilityValue(isSelected ? "已选" : seat.statusLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
    @Environment(\.appearance) private var appearance
    let layout: LibraryLayout
    let selected: LibrarySeat?
    let hiddenIDs: Set<String>
    let select: (LibrarySeat) -> Void
    let onHideSeat: (LibrarySeat) -> Void
    private let labelLength: Int

    @State private var zoom: CGFloat?
    @State private var centerOffset: CGSize = .zero
    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var drag: CGSize = .zero
    @ScaledMetric(relativeTo: .caption) private var preferredLabelSize = 12.0

    init(
        layout: LibraryLayout,
        selected: LibrarySeat?,
        hiddenIDs: Set<String> = [],
        select: @escaping (LibrarySeat) -> Void,
        onHideSeat: @escaping (LibrarySeat) -> Void = { _ in }
    ) {
        self.layout = layout
        self.selected = selected
        self.hiddenIDs = hiddenIDs
        self.select = select
        self.onHideSeat = onHideSeat
        labelLength = layout.seats.reduce(1) { max($0, $1.name.count) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let selected {
                    Text("已选 \(selected.name)").font(.subheadline.weight(.semibold))
                }
                Spacer()
                Button("放大座号", systemImage: "plus.magnifyingglass") { reset(to: nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                Button("适应窗口", systemImage: "arrow.up.left.and.arrow.down.right") { reset(to: 1) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            GeometryReader { viewport in
                map(in: viewport.size)
                    .onChange(of: viewport.size) { _, _ in reset(to: nil) }
            }
        }
    }

    private func map(in viewport: CGSize) -> some View {
        let geometry = LibrarySeatMapGeometry(layout: layout, viewport: viewport)
        let base = zoom ?? geometry.readableZoom(labelLength: labelLength)
        let scale = geometry.clampZoom(base * (pinch?.magnification ?? 1))
        let origin = zoom == nil && base > 1
            ? geometry.clampOffset(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), zoom: base)
            : centerOffset
        let mapOffset = offset(in: geometry, from: base, origin: origin, to: scale,
                               anchor: pinch?.startAnchor ?? .center, drag: drag)
        let cell = geometry.fitCell * scale
        return ZStack {
            ForEach(layout.seats.filter { !hiddenIDs.contains($0.id) }) { seat in
                let point = geometry.position(of: seat, zoom: scale, offset: mapOffset)
                seatButton(seat, cell: cell)
                    .position(point)
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .background(Color.secondary.opacity(0.08), in: PocketStyle.continuous(PocketStyle.Radius.nested))
        .contentShape(Rectangle())
        .clipped()
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { value in
                    let scale = geometry.clampZoom(base * value.magnification)
                    centerOffset = offset(in: geometry, from: base, origin: origin, to: scale,
                                          anchor: value.startAnchor, drag: .zero)
                    zoom = scale
                }
        )
        .highPriorityGesture(
            DragGesture(minimumDistance: 8)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    centerOffset = offset(in: geometry, from: base, origin: origin, to: base,
                                          anchor: .center, drag: value.translation)
                    zoom = base
                },
            including: base > 1 ? .all : .none
        )
    }

    private func seatButton(_ seat: LibrarySeat, cell: CGFloat) -> some View {
        let isSelected = seat.id == selected?.id
        let inset = min(4, cell * 0.12)
        let side = max(0, cell - inset)
        let labelSize = min(preferredLabelSize, side / CGFloat(max(2, seat.name.count)) / 0.68)
        let color: Color = {
            if isSelected { return appearance.resolvedAccentColor }
            if seat.selectable { return appearance.resolvedAccentColor.opacity(0.28) }
            if seat.status == "AWAY" { return Color.orange.opacity(0.35) }
            if ["BOOKED", "IN_USE"].contains(seat.status) { return Color.red.opacity(0.28) }
            return Color.secondary.opacity(0.20)
        }()
        return Button { select(seat) } label: {
            PocketStyle.continuous(min(6, max(4, side * 0.18)))
                .fill(color)
                .overlay {
                    Text(seat.name)
                        .font(.system(size: max(1, labelSize), weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 1)
                        .accessibilityHidden(true)
                }
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!seat.selectable)
        .contextMenu {
            Button {
                onHideSeat(seat)
            } label: {
                Label("隐藏此座位", systemImage: "eye.slash")
            }
        }
        .accessibilityLabel("\(seat.name)，\(seat.statusLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func offset(in geometry: LibrarySeatMapGeometry, from base: CGFloat, origin: CGSize,
                        to scale: CGFloat, anchor: UnitPoint, drag: CGSize) -> CGSize {
        let ratio = scale / base
        let anchorX = (anchor.x - 0.5) * geometry.viewport.width
        let anchorY = (anchor.y - 0.5) * geometry.viewport.height
        return geometry.clampOffset(CGSize(
            width: anchorX + (origin.width - anchorX) * ratio + drag.width,
            height: anchorY + (origin.height - anchorY) * ratio + drag.height
        ), zoom: scale)
    }

    private func reset(to scale: CGFloat?) {
        zoom = scale
        centerOffset = .zero
    }
}

struct LibrarySeatMapGeometry {
    let viewport: CGSize
    let rows: CGFloat
    let columns: CGFloat
    let fitCell: CGFloat

    init(layout: LibraryLayout, viewport: CGSize) {
        self.viewport = viewport
        rows = CGFloat(layout.rows + 1)
        columns = CGFloat(layout.columns + 1)
        fitCell = min(max(0, viewport.width - 12) / columns, max(0, viewport.height - 12) / rows)
    }

    func readableZoom(labelLength: Int) -> CGFloat {
        let labelCell = max(24, CGFloat(labelLength) * 7 + 5)
        return clampZoom(labelCell / max(fitCell, 0.1))
    }

    func clampZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(1, zoom), max(4, 80 / max(fitCell, 0.1)))
    }

    func clampOffset(_ offset: CGSize, zoom: CGFloat) -> CGSize {
        let cell = fitCell * zoom
        let x = max(0, (columns * cell + 12 - viewport.width) / 2)
        let y = max(0, (rows * cell + 12 - viewport.height) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }

    func position(of seat: LibrarySeat, zoom: CGFloat, offset: CGSize) -> CGPoint {
        let cell = fitCell * zoom
        return CGPoint(x: viewport.width / 2 + offset.width + (CGFloat(seat.column) + 0.5 - columns / 2) * cell,
                       y: viewport.height / 2 + offset.height + (CGFloat(seat.row) + 0.5 - rows / 2) * cell)
    }
}

#if OFFLINE_UI_TESTING && targetEnvironment(simulator)
struct LibraryMapTestFixture: View {
    @State private var model = LibraryModel(repository: LibraryRepository { request in
        guard let url = request.url else { throw LibraryIssue.invalidResponse }
        let data: Any
        switch url.path {
        case "/rest/ssoAuth":
            data = ["token": "synthetic-map-seat"]
        case "/rest/v2/user":
            data = ["id": "map-fixture", "username": "map-fixture", "name": "合成测试"]
        case "/rest/v2/free/filters":
            data = ["dates": ["2026-12-02"], "buildings": [[1, "测试馆区"]]]
        case "/rest/v2/room/stats2/1/2026-12-02":
            data = [["roomId": 4, "room": "测试阅览室", "floor": 2]]
        case "/rest/v2/room/layoutByDate/4/2026-12-02":
            data = ["rows": 5, "cols": 9, "layout": [
                "0": ["id": 11, "name": "A01", "type": "seat", "enabled": true, "status": "FREE"],
                "2": ["id": 12, "name": "A02", "type": "seat", "enabled": true, "status": "FREE"],
                "2004": ["id": 14, "name": "C01", "type": "seat", "enabled": true, "status": "FREE"],
                "5009": ["id": 13, "name": "B01", "type": "seat", "enabled": true, "status": "FREE"]
            ]]
        case "/rest/v2/startTimesForSeat/11/2026-12-02":
            data = ["startTimes": [["id": 480, "value": "08:00"]]]
        default:
            throw LibraryIssue.invalidResponse
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw LibraryIssue.invalidResponse }
        let bytes = try JSONSerialization.data(withJSONObject: ["status": "success", "data": data])
        return (bytes, response)
    }, loginService: MapFixtureLoginService())
    @State private var account = SchoolAccountModel(vault: MapFixtureAccountVault())
    @State private var ready = false

    var body: some View {
        NavigationStack {
            if ready {
                LibraryView(model: model, openOfficial: {})
                    .environment(account)
            } else {
                ProgressView()
            }
        }
        .task {
            account.restore()
            model.start(account: account)
            while model.isSigningIn && !Task.isCancelled { await Task.yield() }
            await model.loadFilters()
            if let room = model.rooms?.first { await model.selectRoom(room) }
            ready = model.isAuthorized
        }
    }
}

@MainActor private struct MapFixtureLoginService: LibraryLoginService {
    func begin() async -> Result<LibraryLogin, PocketIssue> {
        .success(LibraryLogin(complete: { _, _ in .success("synthetic-map") }, cancel: {}, end: {}))
    }
}

@MainActor private struct MapFixtureAccountVault: SchoolAccountVault {
    func read() throws -> SchoolAccountRecord? {
        SchoolAccountRecord(credential: SchoolAccountCredential(username: "map-fixture", password: "fixture"), version: "fixture")
    }
    func write(_ record: SchoolAccountRecord) throws {}
    func delete() throws {}
}

#endif
