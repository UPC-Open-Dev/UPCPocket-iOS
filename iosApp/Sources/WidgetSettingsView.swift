import SwiftUI

enum WidgetSnapshotSource: String, CaseIterable, Identifiable, Sendable {
    case timetable, cardBalance, power, todo

    var id: Self { self }

    var title: String {
        switch self {
        case .timetable: "课表（3 组）"
        case .cardBalance: PocketWidget.cardBalance.title
        case .power: PocketWidget.power.title
        case .todo: PocketWidget.todo.title
        }
    }

    func inspect(fileURL: (String) -> URL? = { WidgetContainerPaths.snapshotFileURL(filename: $0) }) -> WidgetSettingsSnapshotState {
        switch self {
        case .timetable:
            return read(TimetableWidgetPayload.self, at: fileURL(TimetableWidgetStore.filename)) { payload in
                let detail: String = switch payload.status {
                case .ready: payload.days.contains { $0.state == .unsynced } ? "部分日期尚未同步" : "课表快照可用"
                case .needsSync: "请先同步或导入课表"
                case .noAccount: "请先设置学校账号"
                case .cleanupRequired: "请在设置中检查课表会话"
                case .outsideTerm: "当前不在课表学期内"
                }
                return (payload.generatedAtEpochMillis, "\(payload.source.label) · \(detail)")
            }
        case .cardBalance:
            return read(CardBalanceWidgetPayload.self, at: fileURL(CardBalanceWidgetStore.filename)) { payload in
                let detail: String = switch payload.status {
                case .ready: payload.totalCents == nil ? "请先查询余额" : "余额快照可用"
                case .loading: "正在读取余额"
                case .cleaning: "正在切换或清理账号数据"
                case .reconfigure, .invalidStudentID: "请检查学校账号"
                case .noAccount: "请先设置学校账号"
                }
                return (payload.generatedAtEpochMillis, detail)
            }
        case .power:
            return read(PowerWidgetPayload.self, at: fileURL(PowerWidgetStore.filename)) { payload in
                (payload.generatedAtEpochMillis, payload.status == .ready ? "电量快照可用" : "请先查询或记录电量")
            }
        case .todo:
            return read(TodoWidgetPayload.self, at: fileURL(TodoWidgetStore.filename)) { payload in
                let detail: String = switch payload.status {
                case .readFailed: "本机待办读取失败"
                case .ready: payload.incompleteCount == 0 ? "暂无未完成待办" : "待办快照可用"
                }
                return (payload.generatedAtEpochMillis, detail)
            }
        }
    }

    private func read<Payload: VersionedWidgetPayload>(
        _: Payload.Type, at url: URL?, metadata: (Payload) -> (Int64, String)
    ) -> WidgetSettingsSnapshotState {
        let store = WidgetSnapshotFileStore<Payload>(fileURL: url)
        switch store.inspect() {
        case .unavailable: return .unavailable
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .available(let payload):
            let (epochMillis, detail) = metadata(payload)
            return .written(at: Date(timeIntervalSince1970: Double(epochMillis) / 1_000), detail: detail)
        }
    }
}

enum WidgetSettingsSnapshotState: Equatable, Sendable {
    case unavailable, missing, unreadable
    case written(at: Date, detail: String)

    var label: String {
        switch self {
        case .unavailable: "App Group 不可用，请检查安装包签名"
        case .missing: "尚未写入，请尝试立即同步"
        case .unreadable: "快照无法读取，请尝试立即同步"
        case .written(let date, _): "已写入 · \(CampusClock.day(date)) \(CampusClock.clockLabel(date))"
        }
    }
}

struct WidgetSettingsView: View {
    let syncSnapshots: () async -> [WidgetSnapshotSource: WidgetSnapshotWriteResult]

    @Environment(\.appearance) private var appearance
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var snapshots: [WidgetSnapshotSource: WidgetSettingsSnapshotState] = [:]
    @State private var results: [WidgetSnapshotSource: WidgetSnapshotWriteResult] = [:]
    @State private var syncing = false
    @State private var readGeneration = 0

    var body: some View {
        PageScroll(maxWidth: 720) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("App Group 快照").font(.headline).accessibilityAddTraits(.isHeader)
                        Text("同步使用 App 中已有的本机数据。写入时间为上海时间，组件显示由系统刷新。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ForEach(WidgetSnapshotSource.allCases) { source in
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(source.title).font(.subheadline.weight(.semibold))
                                if let state = snapshots[source] {
                                    Text(state.label)
                                    if case .written(_, let detail) = state { Text(detail) }
                                } else {
                                    Text("正在检查快照")
                                }
                                if let result = results[source] { Text(result.label) }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityElement(children: .combine)
                        }
                        Button {
                            syncing = true
                            results = [:]
                            Task {
                                results = await syncSnapshots()
                                await refreshStatuses()
                                syncing = false
                            }
                        } label: {
                            if syncing {
                                ProgressView("正在同步")
                            } else {
                                Label("立即同步", systemImage: "arrow.clockwise")
                            }
                        }
                        .pocketPrimaryButton()
                        .disabled(syncing)
                    }
                }

                Text("可添加的小组件").font(.headline).accessibilityAddTraits(.isHeader)
                PocketUniformGrid(
                    mode: dynamicTypeSize.isAccessibilitySize ? .fixed(1) : .adaptive(minimum: 245),
                    spacing: 12
                ) {
                    ForEach(PocketWidget.allCases) { widget in
                        PocketCard(fillHeight: true, contentAlignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(widget.title).font(.subheadline.weight(.semibold))
                                Text(widget.sizeLabel).font(.caption).foregroundStyle(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("如何添加").font(.headline).accessibilityAddTraits(.isHeader)
                        Label("桌面", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                        Text("长按桌面空白处，轻点「编辑 → 添加小组件」或左上角的「＋」。搜索 UPC Pocket，选择组件和尺寸，再轻点「添加小组件」。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Label("锁屏", systemImage: "lock").font(.subheadline.weight(.semibold))
                        Text("长按锁屏，选择「自定 → 锁定屏幕」。轻点时间附近的日期行添加行内组件，或轻点小组件区域添加矩形组件。选择 UPC Pocket 后轻点「完成」。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .tint(appearance.resolvedAccentColor)
                }
            }
        }
        .navigationTitle("桌面与锁屏小组件")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            if scenePhase == .active { await refreshStatuses() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetSnapshotsChanged).receive(on: RunLoop.main)) { _ in
            if scenePhase == .active && !syncing { Task { await refreshStatuses() } }
        }
    }

    private func refreshStatuses() async {
        readGeneration &+= 1
        let generation = readGeneration
        let read = await WidgetSnapshotIO.perform {
            Dictionary(uniqueKeysWithValues: WidgetSnapshotSource.allCases.map { ($0, $0.inspect()) })
        }
        guard !Task.isCancelled, readGeneration == generation else { return }
        snapshots = read
    }
}
