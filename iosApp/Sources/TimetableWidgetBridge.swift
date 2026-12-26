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
        let customCoursesRevision: Int
        let plannerRevision: Int
        let showImported: Bool
        let palette: AppearancePalette
    }

    private let store: TimetableWidgetStore
    private let reloadWidgets: () -> Void
    private let diagnostics: DiagnosticSettingsModel?
    private var clearingAccount = false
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
        planner: LocalPlanner,
        showImported: Bool,
        palette: AppearancePalette,
        now: Date = .now,
        force: Bool = false,
        customCourses: CustomTimetableCourseStore? = nil
    ) async -> WidgetSnapshotWriteResult {
        guard planner.hasSavedAgenda, !clearingAccount, !showImported || imported.hasRestored else { return .deferred }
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
            let cleanup = syncGeneration
            clearingAccount = true
            let cleared = await store.storage.clearAsync()
            guard syncGeneration == cleanup else { return .deferred }
            clearingAccount = false
            guard cleared == .cleared else { return .failed }
            cleanupPending = false
        }

        guard planner.hasSavedAgenda else { return .deferred }
        syncGeneration &+= 1
        let snapshot = SyncSnapshot(
            generation: syncGeneration,
            accountRevision: account.revision,
            accountIsChanging: account.isChanging,
            timetableSession: timetable.session,
            timetableCacheRevision: timetable.cacheRevision,
            importedRevision: imported.revision,
            customCoursesRevision: customCourses?.revision ?? 0,
            plannerRevision: planner.itemsRevision,
            showImported: showImported,
            palette: palette
        )

        let payload = await buildPayload(
            timetable: timetable,
            imported: imported,
            account: account,
            planner: planner,
            showImported: showImported,
            palette: palette,
            now: now,
            customCourses: customCourses
        )
        guard isCurrent(
            snapshot,
            account: account,
            timetable: timetable,
            imported: imported,
            planner: planner,
            showImported: showImported,
            palette: palette,
            customCourses: customCourses
        ) else {
            return .deferred
        }
        return await publish(payload, force: force)
    }

    @discardableResult
    func clearForAccountChange(
        showImported: Bool,
        palette: AppearancePalette,
        now: Date = .now
    ) async throws -> Bool {
        syncGeneration &+= 1
        clearingAccount = true
        let cleanup = syncGeneration
        defer { if syncGeneration == cleanup { clearingAccount = false } }
        let emptyPayload = TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: .noAccount,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            paletteRawValue: palette.rawValue,
            days: []
        )
        let cleared = await store.storage.clearAsync(
            preserving: { showImported && $0.source == .imported },
            replacement: emptyPayload
        )
        if syncGeneration == cleanup { cleanupPending = cleared == .failed }
        if cleared == .failed {
            diagnostics?.record(module: .widget, action: .clear, result: .fail, reason: .cleanup)
            throw SchoolAccountError.cleanup
        }
        if cleared == .cleared, store.isContainerAvailable { reloadWidgets() }
        return true
    }

    func buildPayload(
        timetable: TimetableModel,
        imported: ImportedTimetableStore,
        account: SchoolAccountModel,
        planner: LocalPlanner,
        showImported: Bool,
        palette: AppearancePalette,
        now: Date = .now,
        customCourses: CustomTimetableCourseStore? = nil
    ) async -> TimetableWidgetPayload {
        let generatedAt = Int64(now.timeIntervalSince1970 * 1000)
        let today = WidgetCampusClock.day(now)
        let windowDays = WidgetCampusClock.timetableWindow(containing: today)
        let source: TimetableWidgetSource = showImported ? .imported : .campus
        let agendaByDay = Self.agendaByDay(planner: planner, days: windowDays)
        let mergedTerms = BuiltInTimetableTerms.mergeTerms(
            official: (showImported ? imported.index?.terms : timetable.index.value?.terms) ?? []
        )
        let allCustom = customCourses?.courses ?? []

        func mergeCustom(into day: TimetableWidgetDay, allowOverride: Bool) -> TimetableWidgetDay {
            let customForDay = projectCustomCoursesForDate(allCustom, day: day.day, terms: mergedTerms)
            guard allowOverride, !customForDay.isEmpty else { return day }
            let mappedCustom = customForDay.map { Self.mapCourse($0, time: timetable.time(for: $0)) }
            let combined = (day.courses + mappedCustom).sorted {
                ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id)
            }
            let weekNumber = day.weekNumber ?? BuiltInTimetableTerms.resolveTermWeek(on: day.day, in: mergedTerms)?.week
            return TimetableWidgetDay(
                day: day.day,
                weekNumber: weekNumber,
                state: .courses,
                fetchedAtEpochMillis: day.fetchedAtEpochMillis,
                courses: combined,
                agenda: day.agenda
            )
        }

        func payload(status: TimetableWidgetStatus, days: [TimetableWidgetDay], mergeCustomCourses: Bool = true) -> TimetableWidgetPayload {
            let finalDays = days.map { rawDay in
                var day = mergeCustom(into: rawDay, allowOverride: mergeCustomCourses)
                day.agenda = agendaByDay[day.day] ?? []
                return day
            }
            let effectiveStatus: TimetableWidgetStatus = (mergeCustomCourses && finalDays.contains { $0.state == .courses })
                ? .ready
                : status
            return TimetableWidgetPayload(
                schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
                source: source,
                status: effectiveStatus,
                generatedAtEpochMillis: generatedAt,
                paletteRawValue: palette.rawValue,
                days: finalDays
            )
        }

        func emptyDays() -> [TimetableWidgetDay] {
            windowDays.map { TimetableWidgetDay(day: $0, weekNumber: nil, state: .unsynced, fetchedAtEpochMillis: nil, courses: []) }
        }

        if showImported {
            guard let index = imported.index else {
                return payload(status: .needsSync, days: emptyDays())
            }
            let days = windowDays.map { day -> TimetableWidgetDay in
                guard let selection = index.activeWeek(on: day) else {
                    return TimetableWidgetDay(day: day, weekNumber: nil, state: .outsideTerm, fetchedAtEpochMillis: nil, courses: [])
                }
                guard let week = imported.week(on: day) else {
                    return TimetableWidgetDay(day: day, weekNumber: selection.number, state: .unsynced, fetchedAtEpochMillis: nil, courses: [])
                }
                let courses = week.courses(on: day).map { Self.mapCourse($0, time: timetable.time(for: $0)) }
                return TimetableWidgetDay(
                    day: day,
                    weekNumber: selection.number,
                    state: courses.isEmpty ? .empty : .courses,
                    fetchedAtEpochMillis: Int64(week.fetchedAt.timeIntervalSince1970 * 1000),
                    courses: courses
                )
            }
            return payload(status: days.allSatisfy { $0.state == .outsideTerm } ? .outsideTerm : .ready, days: days)
        }

        if account.isChanging || timetable.session == .clearing || timetable.session == .cleanupRequired {
            return payload(status: .cleanupRequired, days: emptyDays(), mergeCustomCourses: false)
        }

        guard let schoolIndex = timetable.index.value else {
            return payload(status: account.hasSavedAccount ? .needsSync : .noAccount, days: emptyDays())
        }

        var cachedWeeksBySelection: [WeekSelection: SchoolWeek] = [:]
        var days: [TimetableWidgetDay] = []
        for day in windowDays {
            guard !Task.isCancelled else { break }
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
            case .failure:
                days.append(TimetableWidgetDay(day: day, weekNumber: active.number, state: .unsynced, fetchedAtEpochMillis: nil, courses: []))
            }
        }

        return payload(status: days.allSatisfy { $0.state == .outsideTerm } ? .outsideTerm : .ready, days: days)
    }

    private static func agendaByDay(planner: LocalPlanner, days: [String]) -> [String: [TimetableWidgetAgendaItem]] {
        return Dictionary(days.map { day in
            var items: [TimetableWidgetAgendaItem] = []
            var seen = Set<UUID>()
            for todo in planner.dueItems(on: day) where seen.insert(todo.id).inserted {
                guard let due = todo.todo?.dueAt else { continue }
                items.append(TimetableWidgetAgendaItem(
                    id: todo.id, title: todo.title, timeLabel: WidgetCampusClock.clockLabel(due),
                    startMinute: WidgetCampusClock.minuteOfDay(due), isAllDay: false, isTodo: true,
                    dueAtEpochMillis: Int64(due.timeIntervalSince1970 * 1000)
                ))
            }
            for event in planner.items(on: day) where !event.isCompleted && seen.insert(event.id).inserted {
                guard let start = event.scheduledAt, let dayStart = WidgetCampusClock.date(day) else { continue }
                let boundary = WidgetCampusClock.nextMidnight(after: dayStart)
                let startInDay = max(start, dayStart)
                let fullDay = startInDay == dayStart && (event.scheduledEndAt ?? start) >= boundary
                let startLabel = WidgetCampusClock.clockLabel(startInDay)
                let timeLabel: String
                if fullDay {
                    timeLabel = "全天"
                } else if let end = event.scheduledEndAt {
                    let endLabel = end >= boundary ? "24:00" : WidgetCampusClock.clockLabel(end)
                    timeLabel = "\(startLabel)–\(endLabel)"
                } else {
                    timeLabel = startLabel
                }
                items.append(TimetableWidgetAgendaItem(
                    id: event.id, title: event.title, timeLabel: timeLabel,
                    startMinute: WidgetCampusClock.minuteOfDay(startInDay),
                    isAllDay: fullDay, isTodo: false, dueAtEpochMillis: nil
                ))
            }
            items.sort {
                ($0.startMinute, $0.isTodo ? 1 : 0, $0.title, $0.id.uuidString)
                    < ($1.startMinute, $1.isTodo ? 1 : 0, $1.title, $1.id.uuidString)
            }
            return (day, items)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func isCurrent(
        _ snapshot: SyncSnapshot,
        account: SchoolAccountModel,
        timetable: TimetableModel,
        imported: ImportedTimetableStore,
        planner: LocalPlanner,
        showImported: Bool,
        palette: AppearancePalette,
        customCourses: CustomTimetableCourseStore?
    ) -> Bool {
        !Task.isCancelled &&
            syncGeneration == snapshot.generation &&
            account.revision == snapshot.accountRevision &&
            account.isChanging == snapshot.accountIsChanging &&
            timetable.session == snapshot.timetableSession &&
            timetable.cacheRevision == snapshot.timetableCacheRevision &&
            imported.revision == snapshot.importedRevision &&
            (customCourses?.revision ?? 0) == snapshot.customCoursesRevision &&
            planner.itemsRevision == snapshot.plannerRevision &&
            showImported == snapshot.showImported &&
            palette == snapshot.palette &&
            !clearingAccount && (!cleanupPending || showImported)
    }

    private func publish(_ payload: TimetableWidgetPayload, force: Bool) async -> WidgetSnapshotWriteResult {
        await WidgetSnapshotPublisher.publish(
            payload, store: store.storage, contentEquals: { $0.contentEquals($1) },
            itemCount: payload.days.count, diagnostics: diagnostics, force: force, reloadWidgets: reloadWidgets
        )
    }

    private static func mapCourse(_ course: CourseMeeting, time: BellTime?) -> TimetableWidgetCourse {
        TimetableWidgetCourse(
            id: course.id,
            name: course.name,
            location: course.location,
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
