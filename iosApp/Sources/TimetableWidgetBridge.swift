import Foundation

@MainActor
final class TimetableWidgetBridge {
    private struct SyncSnapshot {
        let generation: UInt64
        let accountRevision: Int
        let accountIsChanging: Bool
        let timetableSession: SchoolSession
        let timetableCacheRevision: Int
        let importedRevision: Int
        let showImported: Bool
        let palette: AppearancePalette
    }

    private let store: TimetableWidgetStore
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var lastSyncedContent: TimetableWidgetPayload?
    private var syncGeneration: UInt64 = 0
    private(set) var cleanupPending = false

    init(
        store: TimetableWidgetStore = TimetableWidgetStore(),
        reloadWidgets: @escaping () -> Void = { TimetableWidgetStore.reloadAllTimetableWidgets() },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.store = store
        self.reloadWidgets = reloadWidgets
        self.diagnostics = diagnostics
    }

    @discardableResult
    func sync(
        timetable: TimetableModel,
        imported: ImportedTimetableStore,
        account: SchoolAccountModel,
        showImported: Bool,
        palette: AppearancePalette,
        now: Date = .now,
        force: Bool = false
    ) async -> WidgetSnapshotWriteResult {
        // Skip transient startup states before restore() settles cache index.
        if !showImported && !account.isChanging {
            if case .idle = timetable.index, timetable.session == .signedOut {
                return .deferred
            }
            if timetable.index.isLoading {
                return .deferred
            }
        }

        if !showImported && cleanupPending {
            guard store.clear() else { return .failed }
            cleanupPending = false
        }

        syncGeneration &+= 1
        let snapshot = SyncSnapshot(
            generation: syncGeneration,
            accountRevision: account.revision,
            accountIsChanging: account.isChanging,
            timetableSession: timetable.session,
            timetableCacheRevision: timetable.cacheRevision,
            importedRevision: imported.revision,
            showImported: showImported,
            palette: palette
        )

        let payload = await buildPayload(
            timetable: timetable,
            imported: imported,
            account: account,
            showImported: showImported,
            palette: palette,
            now: now
        )
        guard isCurrent(snapshot, account: account, timetable: timetable, imported: imported, showImported: showImported, palette: palette) else {
            return .deferred
        }
        return publish(payload, force: force)
    }

    @discardableResult
    func clearForAccountChange(
        showImported: Bool,
        imported: ImportedTimetableStore,
        timetable: TimetableModel,
        palette: AppearancePalette,
        now: Date = .now
    ) throws -> Bool {
        syncGeneration &+= 1
        guard !showImported else { return true }
        guard store.clear() else {
            cleanupPending = true
            lastSyncedContent = nil
            diagnostics?.record(module: .widget, action: .clear, result: .fail, reason: .cleanup)
            throw SchoolAccountError.cleanup
        }
        cleanupPending = false
        lastSyncedContent = nil
        let emptyPayload = TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: .noAccount,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            paletteRawValue: palette.rawValue,
            days: []
        )
        publish(emptyPayload)
        return true
    }

    func buildPayload(
        timetable: TimetableModel,
        imported: ImportedTimetableStore,
        account: SchoolAccountModel,
        showImported: Bool,
        palette: AppearancePalette,
        now: Date = .now
    ) async -> TimetableWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)
        let today = WidgetCampusClock.day(now)
        let startDay = WidgetCampusClock.weekStart(containing: today)
        let windowDays = (0..<14).compactMap { WidgetCampusClock.addingDays($0, to: startDay) }

        if showImported {
            guard let index = imported.index else {
                return TimetableWidgetPayload(
                    schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
                    source: .imported,
                    status: .needsSync,
                    generatedAtEpochMillis: generatedAt,
                    paletteRawValue: palette.rawValue,
                    days: []
                )
            }
            let days = windowDays.map { day -> TimetableWidgetDay in
                let weekSelection = index.activeWeek(on: day)
                guard let weekSelection else {
                    return TimetableWidgetDay(day: day, weekNumber: nil, state: .outsideTerm, fetchedAtEpochMillis: nil, courses: [])
                }
                guard let week = imported.week(on: day) else {
                    return TimetableWidgetDay(day: day, weekNumber: weekSelection.number, state: .unsynced, fetchedAtEpochMillis: nil, courses: [])
                }
                let courses = week.courses(on: day).map {
                    Self.mapCourse($0, time: timetable.time(for: $0))
                }
                return TimetableWidgetDay(
                    day: day,
                    weekNumber: weekSelection.number,
                    state: courses.isEmpty ? .empty : .courses,
                    fetchedAtEpochMillis: Int64(week.fetchedAt.timeIntervalSince1970 * 1000),
                    courses: courses
                )
            }
            let status: TimetableWidgetStatus = days.allSatisfy({ $0.state == .outsideTerm }) ? .outsideTerm : .ready
            return TimetableWidgetPayload(
                schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
                source: .imported,
                status: status,
                generatedAtEpochMillis: generatedAt,
                paletteRawValue: palette.rawValue,
                days: days
            )
        }

        if account.isChanging || timetable.session == .clearing || timetable.session == .cleanupRequired {
            return TimetableWidgetPayload(
                schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
                source: .campus,
                status: .cleanupRequired,
                generatedAtEpochMillis: generatedAt,
                paletteRawValue: palette.rawValue,
                days: []
            )
        }

        guard let schoolIndex = timetable.index.value else {
            let status: TimetableWidgetStatus = account.hasSavedAccount ? .needsSync : .noAccount
            return TimetableWidgetPayload(
                schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
                source: .campus,
                status: status,
                generatedAtEpochMillis: generatedAt,
                paletteRawValue: palette.rawValue,
                days: []
            )
        }

        var cachedWeeksBySelection: [WeekSelection: SchoolWeek] = [:]
        var days: [TimetableWidgetDay] = []
        for day in windowDays {
            guard let active = schoolIndex.activeWeek(on: day) else {
                days.append(TimetableWidgetDay(day: day, weekNumber: nil, state: .outsideTerm, fetchedAtEpochMillis: nil, courses: []))
                continue
            }
            let hasOverlap = schoolIndex.terms.filter { $0.week(on: day) != nil }.count > 1
            let resolvedWeek: Result<SchoolWeek, PocketIssue>
            if !hasOverlap, let cached = cachedWeeksBySelection[active] {
                resolvedWeek = .success(cached)
            } else {
                let fetched = await timetable.cachedWeekForWidget(on: day)
                if !hasOverlap, case .success(let week) = fetched {
                    cachedWeeksBySelection[active] = week
                }
                resolvedWeek = fetched
            }

            switch resolvedWeek {
            case .success(let week):
                let courses = week.courses(on: day).map {
                    Self.mapCourse($0, time: timetable.time(for: $0))
                }
                days.append(TimetableWidgetDay(
                    day: day,
                    weekNumber: week.selection.number,
                    state: courses.isEmpty ? .empty : .courses,
                    fetchedAtEpochMillis: Int64(week.fetchedAt.timeIntervalSince1970 * 1000),
                    courses: courses
                ))
            case .failure(.cacheMissing):
                days.append(TimetableWidgetDay(day: day, weekNumber: active.number, state: .unsynced, fetchedAtEpochMillis: nil, courses: []))
            case .failure:
                days.append(TimetableWidgetDay(day: day, weekNumber: active.number, state: .unsynced, fetchedAtEpochMillis: nil, courses: []))
            }
        }

        let status: TimetableWidgetStatus = days.allSatisfy({ $0.state == .outsideTerm }) ? .outsideTerm : .ready
        return TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: status,
            generatedAtEpochMillis: generatedAt,
            paletteRawValue: palette.rawValue,
            days: days
        )
    }

    private func isCurrent(
        _ snapshot: SyncSnapshot,
        account: SchoolAccountModel,
        timetable: TimetableModel,
        imported: ImportedTimetableStore,
        showImported: Bool,
        palette: AppearancePalette
    ) -> Bool {
        syncGeneration == snapshot.generation &&
            account.revision == snapshot.accountRevision &&
            account.isChanging == snapshot.accountIsChanging &&
            timetable.session == snapshot.timetableSession &&
            timetable.cacheRevision == snapshot.timetableCacheRevision &&
            imported.revision == snapshot.importedRevision &&
            showImported == snapshot.showImported &&
            palette == snapshot.palette &&
            (!cleanupPending || showImported)
    }

    @discardableResult
    private func publish(_ payload: TimetableWidgetPayload, force: Bool = false) -> WidgetSnapshotWriteResult {
        if !force, let existing = lastSyncedContent ?? store.load(), payload.contentEquals(existing) {
            lastSyncedContent = existing
            return .unchanged
        }
        let saved = store.save(payload)
        lastSyncedContent = saved ? payload : nil
        diagnostics?.record(
            module: .widget,
            action: .widgetSync,
            result: saved ? .ok : (store.isContainerAvailable ? .fail : .skipped),
            itemCount: payload.days.count
        )
        if saved {
            reloadWidgets()
        }
        return saved ? .written : .failed
    }

    private static func mapCourse(_ course: CourseMeeting, time: BellTime?) -> TimetableWidgetCourse {
        TimetableWidgetCourse(
            id: course.id,
            name: course.name,
            location: course.location,
            teacher: course.teacher,
            firstPeriod: course.firstPeriod,
            lastPeriod: course.lastPeriod,
            startsAt: time?.startsAt,
            endsAt: time?.endsAt,
            startMinute: time?.startMinute,
            endMinute: time?.endMinute,
            colorIndex: CoursePalette.index(for: course.name)
        )
    }
}
