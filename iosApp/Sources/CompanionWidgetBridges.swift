import Foundation

@MainActor
private enum CompanionWidgetPublishHelper {
    static func publish<Payload: VersionedWidgetPayload>(
        _ payload: Payload,
        store: WidgetSnapshotFileStore<Payload>,
        lastSyncedContent: inout Payload?,
        contentEquals: (Payload, Payload?) -> Bool,
        itemCount: Int,
        diagnostics: DiagnosticSettingsModel?,
        reloadWidgets: () -> Void
    ) {
        let existing = lastSyncedContent ?? store.load()
        if contentEquals(payload, existing) {
            lastSyncedContent = existing
            return
        }
        let saved = store.save(payload)
        lastSyncedContent = saved ? payload : nil
        diagnostics?.record(
            module: .widget,
            action: .widgetSync,
            result: saved ? .ok : .skipped,
            itemCount: itemCount
        )
        if saved {
            reloadWidgets()
        }
    }
}

@MainActor
final class CardBalanceWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<CardBalanceWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var lastSyncedContent: CardBalanceWidgetPayload?
    private var syncGeneration: UInt64 = 0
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

    func sync(
        cardBalance: CardBalanceModel,
        account: SchoolAccountModel,
        now: Date = .now
    ) {
        if cleanupPending {
            guard fileStore.clear() else { return }
            cleanupPending = false
        }

        if account.isChanging || cardBalance.busy {
            let cleaning = buildCleaningPayload(now: now)
            publish(cleaning)
            return
        }

        if cardBalance.gate == .loading {
            return
        }
        if cardBalance.gate == .ready && !cardBalance.hasSettledCache && cardBalance.snapshot == nil {
            return
        }

        let payload = buildPayload(cardBalance: cardBalance, now: now)
        publish(payload)
    }

    @discardableResult
    func clearForAccountChange(now: Date = .now) throws -> Bool {
        syncGeneration &+= 1
        guard fileStore.clear() else {
            cleanupPending = true
            lastSyncedContent = nil
            diagnostics?.record(module: .widget, action: .clear, result: .fail, reason: .cleanup)
            throw SchoolAccountError.cleanup
        }
        cleanupPending = false
        lastSyncedContent = nil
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
        publish(empty)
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

    private func publish(_ payload: CardBalanceWidgetPayload) {
        CompanionWidgetPublishHelper.publish(
            payload,
            store: fileStore,
            lastSyncedContent: &lastSyncedContent,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.recentTotalsCents.count,
            diagnostics: diagnostics,
            reloadWidgets: reloadWidgets
        )
    }
}

@MainActor
final class PowerWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<PowerWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var lastSyncedContent: PowerWidgetPayload?

    init(
        fileURL: URL? = nil,
        reloadWidgets: @escaping () -> Void = { PowerWidgetStore.reloadWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.fileStore = WidgetSnapshotFileStore(filename: PowerWidgetStore.filename, fileURL: fileURL)
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    func sync(power: PowerModel, now: Date = .now) {
        guard power.hasRestored else { return }
        let payload = buildPayload(entry: power.entry, now: now)
        CompanionWidgetPublishHelper.publish(
            payload,
            store: fileStore,
            lastSyncedContent: &lastSyncedContent,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.status == .ready ? 1 : 0,
            diagnostics: diagnostics,
            reloadWidgets: reloadWidgets
        )
    }

    func buildPayload(entry: PowerEntry?, now: Date = .now) -> PowerWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)
        guard let entry else {
            return PowerWidgetPayload(
                schemaVersion: PowerWidgetPayload.currentSchemaVersion,
                status: .empty,
                generatedAtEpochMillis: generatedAt,
                building: nil,
                room: nil,
                kwh: nil,
                recordedAtEpochMillis: nil,
                isQueried: false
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
            isQueried: entry.isQueried
        )
    }
}

@MainActor
final class TodoWidgetBridge {
    private let fileStore: WidgetSnapshotFileStore<TodoWidgetPayload>
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var lastSyncedContent: TodoWidgetPayload?

    init(
        fileURL: URL? = nil,
        reloadWidgets: @escaping () -> Void = { TodoWidgetStore.reloadWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.fileStore = WidgetSnapshotFileStore(filename: TodoWidgetStore.filename, fileURL: fileURL)
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    func sync(planner: LocalPlanner, now: Date = .now) {
        let payload = buildPayload(planner: planner, now: now)
        CompanionWidgetPublishHelper.publish(
            payload,
            store: fileStore,
            lastSyncedContent: &lastSyncedContent,
            contentEquals: { $0.contentEquals($1) },
            itemCount: payload.tasks.count,
            diagnostics: diagnostics,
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
