import Foundation

enum WidgetSnapshotWriteResult: Equatable, Sendable {
    case written, unchanged, deferred, failed

    var label: String {
        switch self {
        case .written: "已请求刷新"
        case .unchanged: "快照已是最新"
        case .deferred: "数据正在切换或读取，请稍后重试"
        case .failed: "写入失败，请检查 App Group 或重试"
        }
    }
}

@MainActor
enum WidgetSnapshotPublisher {
    static func publish<Payload: VersionedWidgetPayload>(
        _ payload: Payload,
        store: WidgetSnapshotFileStore<Payload>,
        contentEquals: @escaping @Sendable (Payload, Payload) -> Bool,
        itemCount: Int,
        diagnostics: DiagnosticSettingsModel?,
        force: Bool,
        reloadWidgets: () -> Void
    ) async -> WidgetSnapshotWriteResult {
        guard !Task.isCancelled else { return .deferred }
        let result = await store.publish(payload, force: force, equivalent: contentEquals)
        if result == .unchanged { return .unchanged }
        let saved = result == .written
        diagnostics?.record(
            module: .widget,
            action: .widgetSync,
            result: saved ? .ok : (store.isContainerAvailable ? .fail : .skipped),
            itemCount: itemCount
        )
        if saved { reloadWidgets() }
        return saved ? .written : .failed
    }
}

@MainActor
final class CardBalanceWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<CardBalanceWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var clearingAccount = false
    private var cleanupGeneration = 0
    private(set) var cleanupPending = false

    init(
        fileURL: URL? = nil,
        reloadWidgets: @escaping () -> Void = { CardBalanceWidgetStore.reloadWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.fileStore = WidgetSnapshotFileStore(filename: CardBalanceWidgetStore.filename, fileURL: fileURL)
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    @discardableResult
    func sync(
        cardBalance: CardBalanceModel,
        account: SchoolAccountModel,
        now: Date = .now,
        force: Bool = false
    ) async -> WidgetSnapshotWriteResult {
        guard !clearingAccount else { return .deferred }
        if cleanupPending {
            // Only the account cleanup path can publish while this retry suspends.
            let cleanup = cleanupGeneration
            clearingAccount = true
            let cleared = await fileStore.clearAsync()
            guard cleanupGeneration == cleanup else { return .deferred }
            clearingAccount = false
            guard cleared == .cleared else { return .failed }
            cleanupPending = false
        }

        if account.isChanging || cardBalance.busy {
            return await publish(buildCleaningPayload(now: now), force: force)
        }

        if cardBalance.gate == .loading {
            return .deferred
        }
        if cardBalance.gate == .ready && !cardBalance.hasSettledCache && cardBalance.snapshot == nil {
            return .deferred
        }

        return await publish(buildPayload(cardBalance: cardBalance, now: now), force: force)
    }

    @discardableResult
    func clearForAccountChange(now: Date = .now) async throws -> Bool {
        cleanupGeneration &+= 1
        clearingAccount = true
        let cleanup = cleanupGeneration
        defer { if cleanupGeneration == cleanup { clearingAccount = false } }
        let empty = CardBalanceWidgetPayload(
            schemaVersion: CardBalanceWidgetPayload.currentSchemaVersion,
            status: .noAccount,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            balanceCents: nil,
            transitionCents: nil,
            totalCents: nil,
            balanceText: nil,
            transitionText: nil,
            totalBalanceText: nil,
            fetchedAtEpochMillis: nil,
            recentTotalsCents: []
        )
        let cleared = await fileStore.clearAsync(replacement: empty)
        if cleanupGeneration == cleanup { cleanupPending = cleared == .failed }
        if cleared == .failed {
            diagnostics?.record(module: .widget, action: .clear, result: .fail, reason: .cleanup)
            throw SchoolAccountError.cleanup
        }
        if fileStore.isContainerAvailable { reloadWidgets() }
        return true
    }

    func buildPayload(cardBalance: CardBalanceModel, now: Date = .now) -> CardBalanceWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)

        let status: CardBalanceWidgetStatus = switch cardBalance.gate {
        case .loading: .loading
        case .missing: .noAccount
        case .corrupted, .unavailable: .reconfigure
        case .invalidStudentID: .invalidStudentID
        case .ready: .ready
        }

        guard status == .ready, let snapshot = cardBalance.snapshot else {
            return CardBalanceWidgetPayload(
                schemaVersion: CardBalanceWidgetPayload.currentSchemaVersion,
                status: status,
                generatedAtEpochMillis: generatedAt,
                balanceCents: nil,
                transitionCents: nil,
                totalCents: nil,
                balanceText: nil,
                transitionText: nil,
                totalBalanceText: nil,
                fetchedAtEpochMillis: nil,
                recentTotalsCents: []
            )
        }

        let recentTotals = cardBalance.history
            .sorted { $0.epochMillis < $1.epochMillis }
            .suffix(CardBalanceWidgetPayload.maxHistorySamples)
            .map(\.totalCents)

        return CardBalanceWidgetPayload(
            schemaVersion: CardBalanceWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: generatedAt,
            balanceCents: snapshot.balanceCents,
            transitionCents: snapshot.transitionCents,
            totalCents: snapshot.totalCents,
            balanceText: snapshot.balanceText,
            transitionText: snapshot.transitionText,
            totalBalanceText: snapshot.totalBalanceText,
            fetchedAtEpochMillis: Int64(snapshot.fetchedAt.timeIntervalSince1970 * 1000),
            recentTotalsCents: recentTotals
        )
    }

    private func buildCleaningPayload(now: Date) -> CardBalanceWidgetPayload {
        CardBalanceWidgetPayload(
            schemaVersion: CardBalanceWidgetPayload.currentSchemaVersion,
            status: .cleaning,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            balanceCents: nil,
            transitionCents: nil,
            totalCents: nil,
            balanceText: nil,
            transitionText: nil,
            totalBalanceText: nil,
            fetchedAtEpochMillis: nil,
            recentTotalsCents: []
        )
    }

    @discardableResult
    private func publish(_ payload: CardBalanceWidgetPayload, force: Bool = false) async -> WidgetSnapshotWriteResult {
        await WidgetSnapshotPublisher.publish(
            payload,
            store: fileStore,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.recentTotalsCents.count,
            diagnostics: diagnostics,
            force: force,
            reloadWidgets: reloadWidgets
        )
    }
}

@MainActor
final class PowerWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<PowerWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?

    init(
        fileURL: URL? = nil,
        reloadWidgets: @escaping () -> Void = { PowerWidgetStore.reloadWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.fileStore = WidgetSnapshotFileStore(filename: PowerWidgetStore.filename, fileURL: fileURL)
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    @discardableResult
    func sync(power: PowerModel, campus: CampusChoice = .tangdaowan, now: Date = .now, force: Bool = false) async -> WidgetSnapshotWriteResult {
        guard power.hasRestored else { return .deferred }
        let payload = buildPayload(entry: power.entry(for: campus), campus: campus, now: now)
        return await WidgetSnapshotPublisher.publish(
            payload,
            store: fileStore,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.status == .ready ? 1 : 0,
            diagnostics: diagnostics,
            force: force,
            reloadWidgets: reloadWidgets
        )
    }

    func buildPayload(entry: PowerEntry?, campus: CampusChoice = .tangdaowan, now: Date = .now) -> PowerWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)
        let campusName = campus == .guzhenkou ? campus.name : nil
        guard let entry else {
            return PowerWidgetPayload(
                schemaVersion: PowerWidgetPayload.currentSchemaVersion,
                status: .empty,
                generatedAtEpochMillis: generatedAt,
                building: nil,
                room: nil,
                kwh: nil,
                recordedAtEpochMillis: nil,
                isQueried: false,
                campusName: campusName
            )
        }
        return PowerWidgetPayload(
            schemaVersion: PowerWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: generatedAt,
            building: entry.building,
            room: entry.room,
            kwh: entry.kwh,
            recordedAtEpochMillis: Int64(entry.recordedAt.timeIntervalSince1970 * 1000),
            isQueried: entry.isQueried,
            campusName: campusName
        )
    }
}

@MainActor
final class TodoWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<TodoWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?

    init(
        fileURL: URL? = nil,
        reloadWidgets: @escaping () -> Void = { TodoWidgetStore.reloadWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.fileStore = WidgetSnapshotFileStore(filename: TodoWidgetStore.filename, fileURL: fileURL)
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    @discardableResult
    func sync(planner: LocalPlanner, now: Date = .now, force: Bool = false) async -> WidgetSnapshotWriteResult {
        guard planner.hasSavedAgenda else { return .deferred }
        let payload = buildPayload(planner: planner, now: now)
        return await WidgetSnapshotPublisher.publish(
            payload,
            store: fileStore,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.tasks.count,
            diagnostics: diagnostics,
            force: force,
            reloadWidgets: reloadWidgets
        )
    }

    func buildPayload(planner: LocalPlanner, now: Date = .now) -> TodoWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)
        guard planner.storageIssue == nil else {
            return TodoWidgetPayload(
                schemaVersion: TodoWidgetPayload.currentSchemaVersion,
                status: .readFailed,
                generatedAtEpochMillis: generatedAt,
                incompleteCount: 0,
                completedCount: 0,
                sortModeRawValue: planner.todoSortMode.rawValue,
                tasks: []
            )
        }

        let pending = planner.todoItems(completed: false)
        let completedCount = planner.todoItems(completed: true).count
        let mapped = pending.prefix(TodoWidgetPayload.maxTasks).map { item in
            let importance: TodoWidgetImportance = switch item.todo?.importance ?? .normal {
            case .high: .high
            case .normal: .normal
            case .low: .low
            }
            return TodoWidgetTask(
                id: item.id.uuidString,
                title: item.title,
                dueAtEpochMillis: item.todo?.dueAt.map { Int64($0.timeIntervalSince1970 * 1000) },
                importance: importance
            )
        }

        return TodoWidgetPayload(
            schemaVersion: TodoWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: generatedAt,
            incompleteCount: pending.count,
            completedCount: completedCount,
            sortModeRawValue: planner.todoSortMode.rawValue,
            tasks: mapped
        )
    }
}
