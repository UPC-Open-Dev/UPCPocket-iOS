import Foundation

struct TodayTimetablePresentation: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case inProgress(course: TimetableWidgetCourse, remainingMinutes: Int, endDate: Date)
        case upcoming(course: TimetableWidgetCourse, startDate: Date?)
        case unknownTime(course: TimetableWidgetCourse)
        case ended(lastCourse: TimetableWidgetCourse)
        case empty
        case state(headline: String, detail: String, statusTag: String, isWarning: Bool, openAccount: Bool)
    }

    let today: String
    let dateLabel: String
    let weekNumber: Int?
    let source: TimetableWidgetSource
    let paletteRawValue: String
    let mode: Mode
    let sideCourses: [TimetableWidgetCourse]
    let sideHeader: String
    let fetchedAt: Date?

    var deepLinkURL: URL {
        if case .state(_, _, _, _, let openAccount) = mode, openAccount {
            return TimetableWidgetDeepLink.accountURL
        }
        return TimetableWidgetDeepLink.timetableURL(day: today)
    }

    static func build(from payload: TimetableWidgetPayload?, now: Date = .now) -> Self {
        let today = WidgetCampusClock.day(now)
        let dateLabel = WidgetCampusClock.monthDayWeekday(today)

        guard let payload else {
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: nil,
                source: .campus,
                paletteRawValue: "classic",
                mode: .state(
                    headline: "还没有课表快照",
                    detail: "打开 UPC Pocket 同步或导入课表后，桌面会自动更新。",
                    statusTag: "未同步",
                    isWarning: true,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: nil
            )
        }

        let todayEntry = payload.days.first { $0.day == today }
        let weekNumber = todayEntry?.weekNumber
        let fetchedAt = (todayEntry?.fetchedAtEpochMillis ?? payload.generatedAtEpochMillis) > 0
            ? Date(timeIntervalSince1970: Double(todayEntry?.fetchedAtEpochMillis ?? payload.generatedAtEpochMillis) / 1000.0)
            : nil

        switch payload.status {
        case .noAccount:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "未设置学校账号",
                    detail: "保存账号或导入 V3 课表后，即可在桌面查看今日安排。",
                    statusTag: "未登录",
                    isWarning: true,
                    openAccount: true
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: nil
            )
        case .cleanupRequired:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "需要清理课表缓存",
                    detail: "请打开 App 重试清除课表缓存后重新同步。",
                    statusTag: "待清理",
                    isWarning: true,
                    openAccount: true
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: nil
            )
        case .needsSync:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "课表尚待同步",
                    detail: "打开 App 同步或导入课表后，桌面将自动显示。",
                    statusTag: "未同步",
                    isWarning: true,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: nil
            )
        case .outsideTerm:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "当前不在教学周",
                    detail: "今天不在已同步学期日期范围内。",
                    statusTag: "假期",
                    isWarning: false,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: fetchedAt
            )
        case .ready:
            break
        }

        guard let todayEntry else {
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: nil,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "今日课表待刷新",
                    detail: "打开 App 即可更新今天的课程快照。",
                    statusTag: "未同步",
                    isWarning: true,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: fetchedAt
            )
        }

        switch todayEntry.state {
        case .unsynced:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: todayEntry.weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "本周课表未同步",
                    detail: "打开 App 同步该教学周后，即可离线查看今日安排。",
                    statusTag: "未同步",
                    isWarning: true,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: fetchedAt
            )
        case .outsideTerm:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: todayEntry.weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .state(
                    headline: "当前不在教学周",
                    detail: "今天不在已同步学期日期范围内。",
                    statusTag: "假期",
                    isWarning: false,
                    openAccount: false
                ),
                sideCourses: [],
                sideHeader: "",
                fetchedAt: fetchedAt
            )
        case .empty:
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: todayEntry.weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .empty,
                sideCourses: [],
                sideHeader: "",
                fetchedAt: fetchedAt
            )
        case .courses:
            let courses = todayEntry.courses
            guard !courses.isEmpty else {
                return Self(
                    today: today,
                    dateLabel: dateLabel,
                    weekNumber: todayEntry.weekNumber,
                    source: payload.source,
                    paletteRawValue: payload.paletteRawValue,
                    mode: .empty,
                    sideCourses: [],
                    sideHeader: "",
                    fetchedAt: fetchedAt
                )
            }

            let nowMinute = WidgetCampusClock.minuteOfDay(now)
            if let currentIndex = courses.firstIndex(where: { $0.minuteRange?.contains(nowMinute) == true }),
               let range = courses[currentIndex].minuteRange {
                let current = courses[currentIndex]
                let endDate = WidgetCampusClock.date(on: today, minute: range.upperBound) ?? now
                let remaining = max(1, range.upperBound - nowMinute)
                let upcoming = Array(courses.dropFirst(currentIndex + 1))
                return Self(
                    today: today,
                    dateLabel: dateLabel,
                    weekNumber: todayEntry.weekNumber,
                    source: payload.source,
                    paletteRawValue: payload.paletteRawValue,
                    mode: .inProgress(course: current, remainingMinutes: remaining, endDate: endDate),
                    sideCourses: upcoming,
                    sideHeader: "后续课程",
                    fetchedAt: fetchedAt
                )
            }

            if let nextIndex = courses.firstIndex(where: { ($0.minuteRange?.lowerBound ?? -1) > nowMinute }) {
                let next = courses[nextIndex]
                let startDate = next.minuteRange.flatMap { WidgetCampusClock.date(on: today, minute: $0.lowerBound) }
                let upcoming = Array(courses.dropFirst(nextIndex + 1))
                return Self(
                    today: today,
                    dateLabel: dateLabel,
                    weekNumber: todayEntry.weekNumber,
                    source: payload.source,
                    paletteRawValue: payload.paletteRawValue,
                    mode: .upcoming(course: next, startDate: startDate),
                    sideCourses: upcoming,
                    sideHeader: "后续课程",
                    fetchedAt: fetchedAt
                )
            }

            if let unknownIndex = courses.firstIndex(where: { $0.timeLabel == nil }) {
                let unknown = courses[unknownIndex]
                let rest = Array(courses.dropFirst(unknownIndex + 1))
                return Self(
                    today: today,
                    dateLabel: dateLabel,
                    weekNumber: todayEntry.weekNumber,
                    source: payload.source,
                    paletteRawValue: payload.paletteRawValue,
                    mode: .unknownTime(course: unknown),
                    sideCourses: rest,
                    sideHeader: "后续课程",
                    fetchedAt: fetchedAt
                )
            }

            let last = courses.last!
            let earlier = Array(courses.dropLast())
            return Self(
                today: today,
                dateLabel: dateLabel,
                weekNumber: todayEntry.weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                mode: .ended(lastCourse: last),
                sideCourses: earlier,
                sideHeader: "今日较早",
                fetchedAt: fetchedAt
            )
        }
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

        switch payload.status {
        case .noAccount:
            return Self(
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                today: today,
                state: .unavailable(
                    headline: "未设置学校账号",
                    detail: "保存账号或导入课表后查看今明课表。",
                    openAccount: true
                )
            )
        case .cleanupRequired:
            return Self(
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                today: today,
                state: .unavailable(
                    headline: "需要清理课表缓存",
                    detail: "打开 App 完成清理后重新同步。",
                    openAccount: true
                )
            )
        case .needsSync:
            return Self(
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                today: today,
                state: .unavailable(
                    headline: "今明课表待同步",
                    detail: "打开 App 同步课表后，桌面会自动更新。",
                    openAccount: false
                )
            )
        case .outsideTerm, .ready:
            func makeColumn(day: String, title: String) -> DayColumn {
                let entry = payload.days.first { $0.day == day }
                let fallbackState: TimetableWidgetDayState = payload.status == .outsideTerm ? .outsideTerm : .unsynced
                let resolvedState = entry?.state ?? fallbackState
                return DayColumn(
                    day: day,
                    title: title,
                    dateText: WidgetCampusClock.shortDate(day),
                    weekNumber: entry?.weekNumber,
                    state: resolvedState,
                    courses: resolvedState == .courses ? (entry?.courses ?? []) : []
                )
            }
            return Self(
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                today: today,
                state: .ready(
                    today: makeColumn(day: today, title: "今天"),
                    tomorrow: makeColumn(day: tomorrow, title: "明天")
                )
            )
        }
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
    }

    enum State: Equatable, Sendable {
        case days([DayRow])
        case emptyWeek
        case unavailable(headline: String, detail: String, openAccount: Bool)
    }

    let today: String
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
        return TimetableWidgetDeepLink.timetableURL(day: today)
    }

    static func build(from payload: TimetableWidgetPayload?, now: Date = .now) -> Self {
        let today = WidgetCampusClock.day(now)
        let weekStart = WidgetCampusClock.weekStart(containing: today)
        let weekEnd = WidgetCampusClock.addingDays(6, to: weekStart) ?? today
        let rangeLabel = "\(WidgetCampusClock.shortDate(weekStart))–\(WidgetCampusClock.shortDate(weekEnd))"

        guard let payload else {
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: nil,
                source: .campus,
                paletteRawValue: "classic",
                state: .unavailable(
                    headline: "还没有课表快照",
                    detail: "打开 App 同步或导入课表后，桌面将显示本周七天安排。",
                    openAccount: false
                )
            )
        }

        switch payload.status {
        case .noAccount:
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: nil,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "未设置学校账号",
                    detail: "保存账号或导入课表后查看本周安排。",
                    openAccount: true
                )
            )
        case .cleanupRequired:
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: nil,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "需要清理课表缓存",
                    detail: "打开 App 完成清理后重新同步。",
                    openAccount: true
                )
            )
        case .needsSync:
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: nil,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "本周课表待同步",
                    detail: "打开 App 同步该周后，桌面会自动刷新。",
                    openAccount: false
                )
            )
        case .outsideTerm:
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: nil,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "当前不在教学周",
                    detail: "本周日期位于校方学期范围之外。",
                    openAccount: false
                )
            )
        case .ready:
            break
        }

        let rows: [DayRow] = (0..<7).compactMap { offset -> DayRow? in
            guard let day = WidgetCampusClock.addingDays(offset, to: weekStart) else { return nil }
            let entry = payload.days.first { $0.day == day }
            let dayState = entry?.state ?? .unsynced
            return DayRow(
                day: day,
                weekday: WidgetCampusClock.weekdayShort(day),
                singleWeekday: WidgetCampusClock.singleWeekday(day),
                shortDate: WidgetCampusClock.shortDate(day),
                isToday: day == today,
                state: dayState,
                courses: dayState == .courses ? (entry?.courses ?? []) : []
            )
        }

        let weekNumber = rows.compactMap { row in
            payload.days.first { $0.day == row.day }?.weekNumber
        }.first

        if rows.allSatisfy({ $0.state == .unsynced }) {
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "本周课表待同步",
                    detail: "打开 App 同步该教学周后，桌面会自动刷新。",
                    openAccount: false
                )
            )
        }
        if rows.allSatisfy({ $0.state == .outsideTerm }) {
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .unavailable(
                    headline: "当前不在教学周",
                    detail: "本周日期不在已同步学期范围内。",
                    openAccount: false
                )
            )
        }
        if rows.allSatisfy({ $0.state == .empty }) {
            return Self(
                today: today,
                weekStart: weekStart,
                weekEnd: weekEnd,
                rangeLabel: rangeLabel,
                weekNumber: weekNumber,
                source: payload.source,
                paletteRawValue: payload.paletteRawValue,
                state: .emptyWeek
            )
        }

        return Self(
            today: today,
            weekStart: weekStart,
            weekEnd: weekEnd,
            rangeLabel: rangeLabel,
            weekNumber: weekNumber,
            source: payload.source,
            paletteRawValue: payload.paletteRawValue,
            state: .days(rows)
        )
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
        boundaryDates.insert(nextMidnight)

        let sorted = Array(boundaryDates.sorted().prefix(24))
        return (entries: sorted, reloadAfter: nextMidnight)
    }
}
