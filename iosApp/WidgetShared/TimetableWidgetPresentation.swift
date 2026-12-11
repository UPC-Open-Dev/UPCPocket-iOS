import Foundation

struct TodayTimetablePresentation: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case inProgress(course: TimetableWidgetCourse, remainingMinutes: Int, endDate: Date)
        case upcoming(course: TimetableWidgetCourse, startDate: Date?)
        case unknownTime(course: TimetableWidgetCourse)
        case ended(lastCourse: TimetableWidgetCourse)
        case empty
        case agenda(TimetableWidgetAgendaItem)
        case state(headline: String, detail: String, statusTag: String, isWarning: Bool, openAccount: Bool)
    }

    let today: String
    let dateLabel: String
    let weekNumber: Int?
    let source: TimetableWidgetSource
    let paletteRawValue: String
    let mode: Mode
    let sideCourses: [TimetableWidgetCourse]
    let sideAgenda: [TimetableWidgetAgendaItem]
    let sideHeader: String
    let fetchedAt: Date?

    var deepLinkURL: URL {
        if case .state(_, _, _, _, let openAccount) = mode, openAccount {
            return TimetableWidgetDeepLink.accountURL
        }
        return TimetableWidgetDeepLink.timetableURL(day: today)
    }

    static func build(from payload: TimetableWidgetPayload?, now: Date = .now, includeAgenda: Bool = true) -> Self {
        let today = WidgetCampusClock.day(now)
        let entry = payload?.days.first { $0.day == today }
        let dateLabel = WidgetCampusClock.monthDayWeekday(today)
        let fetchedAt = (entry?.fetchedAtEpochMillis ?? payload?.generatedAtEpochMillis).flatMap { millis in
            millis > 0 ? Date(timeIntervalSince1970: Double(millis) / 1000) : nil
        }
        let agenda = includeAgenda ? (entry?.agenda ?? []) : []

        func model(_ mode: Mode, courses: [TimetableWidgetCourse] = [], sideHeader: String = "") -> Self {
            let resolved: Mode
            let sideAgenda: [TimetableWidgetAgendaItem]
            switch mode {
            case .inProgress, .upcoming, .unknownTime, .agenda:
                resolved = mode
                sideAgenda = agenda
            case .ended, .empty, .state:
                resolved = agenda.first.map(Mode.agenda) ?? mode
                sideAgenda = Array(agenda.dropFirst())
            }

            return Self(today: today, dateLabel: dateLabel, weekNumber: entry?.weekNumber,
                        source: payload?.source ?? .campus, paletteRawValue: payload?.paletteRawValue ?? "classic",
                        mode: resolved, sideCourses: courses, sideAgenda: sideAgenda, sideHeader: sideHeader,
                        fetchedAt: fetchedAt)
        }

        guard let payload else {
            return model(.state(headline: "还没有课表快照", detail: "打开 UPC Pocket 同步或导入课表后，桌面会自动更新。",
                                statusTag: "未同步", isWarning: true, openAccount: false))
        }

        switch payload.status {
        case .noAccount:
            return model(.state(headline: "未设置学校账号", detail: "保存账号或导入 V3 课表后，即可在桌面查看今日安排。",
                                statusTag: "未登录", isWarning: true, openAccount: true))
        case .cleanupRequired:
            return model(.state(headline: "需要清理课表缓存", detail: "请打开 App 重试清除课表缓存后重新同步。",
                                statusTag: "待清理", isWarning: true, openAccount: true))
        case .needsSync:
            return model(.state(headline: "课表尚待同步", detail: "打开 App 同步或导入课表后，桌面将自动显示。",
                                statusTag: "未同步", isWarning: true, openAccount: false))
        case .ready, .outsideTerm:
            break
        }

        guard let entry else {
            return model(.state(headline: "今日课表待刷新", detail: "打开 App 即可更新今天的课程快照。",
                                statusTag: "未同步", isWarning: true, openAccount: false))
        }

        switch entry.state {
        case .unsynced:
            return model(.state(headline: "本周课表未同步", detail: "打开 App 同步该教学周后，即可离线查看今日安排。",
                                statusTag: "未同步", isWarning: true, openAccount: false))
        case .outsideTerm:
            return model(.state(headline: "当前不在教学周", detail: "今天不在已同步学期日期范围内。",
                                statusTag: "假期", isWarning: false, openAccount: false))
        case .empty:
            return model(.empty)
        case .courses:
            break
        }

        let courses = entry.courses
        let minute = WidgetCampusClock.minuteOfDay(now)
        if let i = courses.firstIndex(where: { $0.minuteRange?.contains(minute) == true }),
           let range = courses[i].minuteRange {
            return model(.inProgress(course: courses[i], remainingMinutes: range.upperBound - minute,
                                     endDate: WidgetCampusClock.date(on: today, minute: range.upperBound) ?? now),
                         courses: Array(courses.dropFirst(i + 1)), sideHeader: "后续课程")
        }
        if let i = courses.firstIndex(where: { ($0.minuteRange?.lowerBound ?? -1) > minute }) {
            let start = courses[i].minuteRange.flatMap { WidgetCampusClock.date(on: today, minute: $0.lowerBound) }
            return model(.upcoming(course: courses[i], startDate: start),
                         courses: Array(courses.dropFirst(i + 1)), sideHeader: "后续课程")
        }
        if let i = courses.firstIndex(where: { $0.timeLabel == nil }) {
            return model(.unknownTime(course: courses[i]), courses: Array(courses.dropFirst(i + 1)), sideHeader: "后续课程")
        }
        guard let last = courses.last else { return model(.empty) }
        return model(.ended(lastCourse: last), courses: Array(courses.dropLast()), sideHeader: "今日较早")
    }
}

struct TodayTomorrowPresentation: Equatable, Sendable {
    struct DayColumn: Equatable, Identifiable, Sendable {
        var id: String { day }
        let day: String
        let title: String
        let dateText: String
        let weekNumber: Int?
        let state: TimetableWidgetDayState
        let courses: [TimetableWidgetCourse]
        let agenda: [TimetableWidgetAgendaItem]
    }

    enum State: Equatable, Sendable {
        case ready(today: DayColumn, tomorrow: DayColumn)
        case unavailable(headline: String, detail: String, openAccount: Bool)
    }

    let source: TimetableWidgetSource
    let paletteRawValue: String
    let today: String
    let state: State

    var deepLinkURL: URL {
        if case .unavailable(_, _, let openAccount) = state, openAccount {
            return TimetableWidgetDeepLink.accountURL
        }
        return TimetableWidgetDeepLink.timetableURL(day: today)
    }

    static func build(from payload: TimetableWidgetPayload?, now: Date = .now) -> Self {
        let today = WidgetCampusClock.day(now)
        let tomorrow = WidgetCampusClock.addingDays(1, to: today) ?? today

        guard let payload else {
            return Self(
                source: .campus,
                paletteRawValue: "classic",
                today: today,
                state: .unavailable(
                    headline: "还没有课表快照",
                    detail: "打开 App 同步或导入课表后，即可查看今明两天安排。",
                    openAccount: false
                )
            )
        }

        let entries = payload.days.filter { $0.day == today || $0.day == tomorrow }
        if !entries.contains(where: { !$0.agenda.isEmpty }), let error = payload.status.timetableUnavailable {
            return Self(source: payload.source, paletteRawValue: payload.paletteRawValue, today: today,
                        state: .unavailable(headline: error.headline, detail: error.detail, openAccount: error.openAccount))
        }

        func makeColumn(_ day: String, title: String) -> DayColumn {
            let entry = entries.first { $0.day == day }
            let state = payload.status.timetableUnavailable != nil
                ? .unsynced : (entry?.state ?? (payload.status == .outsideTerm ? .outsideTerm : .unsynced))
            return DayColumn(day: day, title: title, dateText: WidgetCampusClock.shortDate(day),
                             weekNumber: entry?.weekNumber, state: state,
                             courses: state == .courses ? (entry?.courses ?? []) : [], agenda: entry?.agenda ?? [])
        }

        return Self(source: payload.source, paletteRawValue: payload.paletteRawValue, today: today,
                    state: .ready(today: makeColumn(today, title: "今天"), tomorrow: makeColumn(tomorrow, title: "明天")))
    }
}

struct WeekTimetablePresentation: Equatable, Sendable {
    struct DayRow: Equatable, Identifiable, Sendable {
        var id: String { day }
        let day: String
        let weekday: String
        let singleWeekday: String
        let shortDate: String
        let isToday: Bool
        let state: TimetableWidgetDayState
        let courses: [TimetableWidgetCourse]
        let agenda: [TimetableWidgetAgendaItem]
    }

    enum State: Equatable, Sendable {
        case days([DayRow])
        case emptyWeek
        case unavailable(headline: String, detail: String, openAccount: Bool)
    }

    let today: String
    let offset: Int
    let weekStart: String
    let weekEnd: String
    let rangeLabel: String
    let weekNumber: Int?
    let source: TimetableWidgetSource
    let paletteRawValue: String
    let state: State

    var deepLinkURL: URL {
        if case .unavailable(_, _, let openAccount) = state, openAccount {
            return TimetableWidgetDeepLink.accountURL
        }
        return TimetableWidgetDeepLink.timetableURL(day: offset == 0 ? today : weekStart)
    }

    static func build(from payload: TimetableWidgetPayload?, now: Date = .now, offset: Int = 0) -> Self {
        let today = WidgetCampusClock.day(now)
        let offset = TimetableWeekOffsetStore.Selection.clamped(offset)
        let anchor = WidgetCampusClock.weekStart(containing: today)
        let weekStart = WidgetCampusClock.addingDays(offset * 7, to: anchor) ?? today
        let weekEnd = WidgetCampusClock.addingDays(6, to: weekStart) ?? today
        let rangeLabel = "\(WidgetCampusClock.shortDate(weekStart))–\(WidgetCampusClock.shortDate(weekEnd))"

        func model(_ state: State, week: Int? = nil) -> Self {
            Self(today: today, offset: offset, weekStart: weekStart, weekEnd: weekEnd,
                 rangeLabel: rangeLabel, weekNumber: week, source: payload?.source ?? .campus,
                 paletteRawValue: payload?.paletteRawValue ?? "classic", state: state)
        }

        guard let payload else {
            return model(.unavailable(headline: "还没有课表快照", detail: "打开 App 同步或导入课表后，桌面将显示七天安排。", openAccount: false))
        }

        let entries = payload.days.filter { (weekStart...weekEnd).contains($0.day) }
        let error = payload.status.timetableUnavailable
        if !entries.contains(where: { !$0.agenda.isEmpty }), let error {
            return model(.unavailable(headline: error.headline, detail: error.detail, openAccount: error.openAccount))
        }

        let rows = (0..<7).compactMap { offset -> DayRow? in
            guard let day = WidgetCampusClock.addingDays(offset, to: weekStart) else { return nil }
            let entry = entries.first { $0.day == day }
            let state = error != nil ? .unsynced : (entry?.state ?? .unsynced)
            return DayRow(day: day, weekday: WidgetCampusClock.weekdayShort(day),
                          singleWeekday: WidgetCampusClock.singleWeekday(day), shortDate: WidgetCampusClock.shortDate(day),
                          isToday: day == today, state: state, courses: state == .courses ? (entry?.courses ?? []) : [],
                          agenda: entry?.agenda ?? [])
        }
        let weekNumber = entries.compactMap(\.weekNumber).first
        if rows.allSatisfy({ $0.agenda.isEmpty }) {
            if rows.allSatisfy({ $0.state == .unsynced }) {
                return model(.unavailable(headline: "该周课表待同步", detail: "打开 App 同步该教学周后，桌面会自动刷新。",
                                          openAccount: false), week: weekNumber)
            }
            if rows.allSatisfy({ $0.state == .outsideTerm }) {
                return model(.unavailable(headline: "当前不在教学周", detail: "该周日期不在已同步学期范围内。",
                                          openAccount: false), week: weekNumber)
            }
            if rows.allSatisfy({ $0.state == .empty }) { return model(.emptyWeek, week: weekNumber) }
        }
        return model(.days(rows), week: weekNumber)
    }
}

private extension TimetableWidgetStatus {
    var timetableUnavailable: (headline: String, detail: String, openAccount: Bool)? {
        switch self {
        case .noAccount: ("未设置学校账号", "保存账号或导入课表后查看课程。", true)
        case .cleanupRequired: ("需要清理课表缓存", "打开 App 完成清理后重新同步。", true)
        case .needsSync: ("课表待同步", "打开 App 同步课表后，桌面会自动更新。", false)
        case .ready, .outsideTerm: nil
        }
    }
}

enum TimetableWidgetItem: Identifiable {
    case course(TimetableWidgetCourse)
    case agenda(TimetableWidgetAgendaItem)

    var id: String {
        switch self {
        case .course(let item): "course-\(item.id)"
        case .agenda(let item): "agenda-\(item.id)"
        }
    }

    private var startMinute: Int {
        switch self {
        case .course(let item): item.startMinute ?? 24 * 60 + item.firstPeriod
        case .agenda(let item): item.startMinute
        }
    }

    static func visible(courses: [TimetableWidgetCourse], agenda: [TimetableWidgetAgendaItem], limit: Int) -> [Self] {
        guard limit > 0 else { return [] }
        let courses = courses.map(Self.course)
        let agenda = agenda.map(Self.agenda)
        let ordered = (courses + agenda).sorted { ($0.startMinute, $0.id) < ($1.startMinute, $1.id) }
        var visible = Array(ordered.prefix(limit))
        if limit > 1, let first = agenda.first, visible.allSatisfy({ if case .course = $0 { true } else { false } }) {
            visible[visible.count - 1] = first
        }
        if limit > 1, let first = courses.first, visible.allSatisfy({ if case .agenda = $0 { true } else { false } }) {
            visible[visible.count - 1] = first
        }
        return visible
    }
}

enum TimetableWidgetTimeline {
    static func entryDates(for payload: TimetableWidgetPayload?, from now: Date) -> (entries: [Date], reloadAfter: Date) {
        let today = WidgetCampusClock.day(now)
        let tomorrow = WidgetCampusClock.addingDays(1, to: today)
        let nextMidnight = tomorrow.flatMap { WidgetCampusClock.date(on: $0, minute: 0) }
            ?? now.addingTimeInterval(3600)

        var boundaryDates: Set<Date> = [now]
        if let todayCourses = payload?.days.first(where: { $0.day == today })?.courses {
            for course in todayCourses {
                guard let range = course.minuteRange else { continue }
                if let start = WidgetCampusClock.date(on: today, minute: range.lowerBound), start > now, start < nextMidnight {
                    boundaryDates.insert(start)
                }
                if let end = WidgetCampusClock.date(on: today, minute: range.upperBound), end > now, end < nextMidnight {
                    boundaryDates.insert(end)
                }
            }
        }
        if let items = payload?.days.first(where: { $0.day == today })?.agenda {
            for item in items {
                guard let due = item.dueAtEpochMillis else { continue }
                let date = Date(timeIntervalSince1970: Double(due) / 1000).addingTimeInterval(1)
                if date > now, date < nextMidnight { boundaryDates.insert(date) }
            }
        }
        return (entries: Array(boundaryDates.sorted().prefix(23)) + [nextMidnight], reloadAfter: nextMidnight)
    }
}
