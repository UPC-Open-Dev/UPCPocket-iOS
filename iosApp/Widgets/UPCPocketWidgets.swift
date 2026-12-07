import SwiftUI
import WidgetKit

struct TimetableWidgetEntry: TimelineEntry {
    let date: Date
    let payload: TimetableWidgetPayload?
}

struct TimetableWidgetTimelineProvider: TimelineProvider {
    private let store = TimetableWidgetStore()

    func placeholder(in context: Context) -> TimetableWidgetEntry {
        TimetableWidgetEntry(date: .now, payload: Self.placeholderPayload(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (TimetableWidgetEntry) -> Void) {
        let now = Date.now
        let payload = store.load() ?? (context.isPreview ? Self.placeholderPayload(now: now) : nil)
        completion(TimetableWidgetEntry(date: now, payload: payload))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimetableWidgetEntry>) -> Void) {
        let now = Date.now
        let payload = store.load()
        let schedule = TimetableWidgetTimeline.entryDates(for: payload, from: now)
        let entries = schedule.entries.map { TimetableWidgetEntry(date: $0, payload: payload) }
        completion(Timeline(entries: entries, policy: .after(schedule.reloadAfter)))
    }

    private static func placeholderPayload(now: Date) -> TimetableWidgetPayload {
        let today = WidgetCampusClock.day(now)
        let weekStart = WidgetCampusClock.weekStart(containing: today)
        let tomorrow = WidgetCampusClock.addingDays(1, to: today) ?? today
        let sampleToday = [
            TimetableWidgetCourse(
                id: "sample-1",
                name: "高等数学（上）",
                location: "讲堂群 101",
                teacher: nil,
                firstPeriod: 1,
                lastPeriod: 2,
                startsAt: "08:00",
                endsAt: "09:40",
                startMinute: 480,
                endMinute: 580,
                colorIndex: WidgetCoursePalette.paletteIndex(for: "高等数学（上）")
            ),
            TimetableWidgetCourse(
                id: "sample-2",
                name: "大学物理实验",
                location: "基础实验楼 A204",
                teacher: nil,
                firstPeriod: 3,
                lastPeriod: 4,
                startsAt: "10:00",
                endsAt: "11:40",
                startMinute: 600,
                endMinute: 700,
                colorIndex: WidgetCoursePalette.paletteIndex(for: "大学物理实验")
            ),
        ]
        let sampleTomorrow = [
            TimetableWidgetCourse(
                id: "sample-3",
                name: "程序设计基础",
                location: "东环 202",
                teacher: nil,
                firstPeriod: 3,
                lastPeriod: 4,
                startsAt: "10:00",
                endsAt: "11:40",
                startMinute: 600,
                endMinute: 700,
                colorIndex: WidgetCoursePalette.paletteIndex(for: "程序设计基础")
            ),
        ]
        let days = (0..<7).compactMap { offset -> TimetableWidgetDay? in
            guard let day = WidgetCampusClock.addingDays(offset, to: weekStart) else { return nil }
            if day == today {
                return TimetableWidgetDay(day: day, weekNumber: 6, state: .courses, fetchedAtEpochMillis: nil, courses: sampleToday)
            }
            if day == tomorrow {
                return TimetableWidgetDay(day: day, weekNumber: 6, state: .courses, fetchedAtEpochMillis: nil, courses: sampleTomorrow)
            }
            return TimetableWidgetDay(day: day, weekNumber: 6, state: .empty, fetchedAtEpochMillis: nil, courses: [])
        }
        return TimetableWidgetPayload(
            schemaVersion: TimetableWidgetPayload.currentSchemaVersion,
            source: .campus,
            status: .ready,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            paletteRawValue: "classic",
            days: days
        )
    }
}

@main
struct UPCPocketWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayTimetableWidget()
        TodayTomorrowTimetableWidget()
        WeekTimetableWidget()
        CardBalanceWidget()
        PowerWidget()
        TodoWidget()
    }
}

struct TodayTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TimetableWidgetKind.today, provider: TimetableWidgetTimelineProvider()) { entry in
            TodayTimetableWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.today.title)
        .description("显示今天正在上、即将开始或刚结束的课程与后续安排。")
        .supportedFamilies(PocketWidget.today.families)
    }
}

struct TodayTomorrowTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TimetableWidgetKind.todayTomorrow, provider: TimetableWidgetTimelineProvider()) { entry in
            TodayTomorrowWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.todayTomorrow.title)
        .description("同屏对比今天与明天的课程节次和名称。")
        .supportedFamilies(PocketWidget.todayTomorrow.families)
    }
}

struct WeekTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TimetableWidgetKind.week, provider: TimetableWidgetTimelineProvider()) { entry in
            WeekTimetableWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.week.title)
        .description("查看周日至周六本周七天课程概览。")
        .supportedFamilies(PocketWidget.week.families)
    }
}

private struct TodayTimetableWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimetableWidgetEntry

    var body: some View {
        let model = TodayTimetablePresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: TodayTimetablePresentation) -> some View {
        switch family {
        case .accessoryInline:
            inlineAccessory(model)
        case .accessoryRectangular:
            rectangularAccessory(model)
        case .systemMedium:
            mediumTodayView(model)
        default:
            smallTodayView(model)
        }
    }

    @ViewBuilder
    private func inlineAccessory(_ model: TodayTimetablePresentation) -> some View {
        switch model.mode {
        case .inProgress(let course, let remaining, _):
            Label("\(course.name) · 剩\(remaining)分", systemImage: "calendar")
        case .upcoming(let course, _):
            Label("\(course.startsAt ?? course.compactPeriodLabel) \(course.name)", systemImage: "calendar")
        case .unknownTime(let course):
            Label("\(course.compactPeriodLabel) \(course.name)", systemImage: "calendar")
        case .ended:
            Label("今日课程已结束", systemImage: "checkmark.circle")
        case .empty:
            Label("今日无课", systemImage: "sun.max")
        case .state(let headline, _, _, _, _):
            Label(headline, systemImage: "calendar.badge.exclamationmark")
        }
    }

    @ViewBuilder
    private func rectangularAccessory(_ model: TodayTimetablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch model.mode {
            case .inProgress(let course, let remaining, _):
                Text("上课中 · 剩 \(remaining) 分钟")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(course.name)
                    .font(.headline)
                    .lineLimit(1)
                Text([course.timeLabel ?? course.periodLabel, course.location].compactMap { nonEmpty($0) }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .upcoming(let course, _):
                Text("下一节 · \(course.startsAt ?? course.compactPeriodLabel)")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(course.name)
                    .font(.headline)
                    .lineLimit(1)
                if let location = nonEmpty(course.location) {
                    Text(location)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            case .unknownTime(let course):
                Text(course.compactPeriodLabel)
                    .font(.caption2.weight(.semibold))
                Text(course.name)
                    .font(.headline)
                    .lineLimit(1)
                if let location = nonEmpty(course.location) {
                    Text(location)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            case .ended(let last):
                Text("今日已结束")
                    .font(.caption2.weight(.semibold))
                Text(last.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text("明日安排可在 App 查看")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .empty:
                Text(model.dateLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("今日无课")
                    .font(.headline)
                    .widgetAccentable()
            case .state(let headline, _, let tag, _, _):
                Text(tag)
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func smallTodayView(_ model: TodayTimetablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            todayHeader(model, compact: true)
            Spacer(minLength: 2)
            mainCourseBlock(model, showTeacher: false)
            Spacer(minLength: 2)
            todayFooter(model, compact: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumTodayView(_ model: TodayTimetablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            todayHeader(model, compact: false)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    mainCourseBlock(model, showTeacher: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                if !model.sideCourses.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.sideHeader)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(model.sideCourses.prefix(3)) { course in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(WidgetCoursePalette.color(for: course.colorIndex, paletteRawValue: model.paletteRawValue))
                                    .frame(width: 3, height: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(course.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Text([course.startsAt ?? course.compactPeriodLabel, nonEmpty(course.location)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        if model.sideCourses.count > 3 {
                            Text("还有 \(model.sideCourses.count - 3) 节")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            todayFooter(model, compact: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func todayHeader(_ model: TodayTimetablePresentation, compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(compact ? WidgetCampusClock.shortDate(model.today) + " " + WidgetCampusClock.weekdayShort(model.today) : model.dateLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let weekNumber = model.weekNumber {
                Text("第\(weekNumber)周")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            statusBadge(model)
        }
    }

    @ViewBuilder
    private func statusBadge(_ model: TodayTimetablePresentation) -> some View {
        switch model.mode {
        case .inProgress:
            Text("上课中")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .widgetAccentable()
        case .upcoming:
            Text("下一节")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .widgetAccentable()
        case .unknownTime:
            Text("待定")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        case .ended:
            Text("已结束")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        case .empty:
            Text("无课")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        case .state(_, _, let tag, let isWarning, _):
            Text(tag)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isWarning ? .orange : .secondary)
        }
    }

    @ViewBuilder
    private func mainCourseBlock(_ model: TodayTimetablePresentation, showTeacher: Bool) -> some View {
        switch model.mode {
        case .inProgress(let course, let remaining, let endDate):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                HStack(spacing: 4) {
                    Text(course.timeLabel ?? course.periodLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if endDate > entry.date {
                        Text("剩 \(remaining) 分")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .widgetAccentable()
                    }
                }
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if showTeacher, let teacher = nonEmpty(course.teacher) {
                    Text(teacher)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        case .upcoming(let course, _):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                Text(course.timeLabel ?? course.periodLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if showTeacher, let teacher = nonEmpty(course.teacher) {
                    Text(teacher)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        case .unknownTime(let course):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                Text(course.periodLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        case .ended(let last):
            courseHeadline(last, paletteRawValue: model.paletteRawValue) {
                Text("今日课程已结束 · \(last.timeLabel ?? last.periodLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .empty:
            VStack(alignment: .leading, spacing: 4) {
                Text("今日无课")
                    .font(.headline.weight(.bold))
                Text(model.source == .imported ? "已导入课表显示今天没有排课" : "已同步范围内今天没有排课")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        case .state(let headline, let detail, _, _, _):
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.headline.weight(.bold))
                    .lineLimit(2)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }

    private func courseHeadline<Meta: View>(
        _ course: TimetableWidgetCourse,
        paletteRawValue: String,
        @ViewBuilder meta: () -> Meta
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(WidgetCoursePalette.color(for: course.colorIndex, paletteRawValue: paletteRawValue))
                .frame(width: 4)
                .frame(maxHeight: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(course.name)
                    .font(.headline.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.88)
                meta()
            }
        }
    }

    @ViewBuilder
    private func todayFooter(_ model: TodayTimetablePresentation, compact: Bool) -> some View {
        if let fetchedAt = model.fetchedAt {
            HStack(spacing: 4) {
                if !compact && model.source == .imported {
                    Text("导入课表 ·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text("更新于 \(WidgetCampusClock.clockLabel(fetchedAt))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

private struct TodayTomorrowWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimetableWidgetEntry

    var body: some View {
        let model = TodayTomorrowPresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: TodayTomorrowPresentation) -> some View {
        switch model.state {
        case .unavailable(let headline, let detail, _):
            VStack(alignment: .leading, spacing: 6) {
                Text("今明课表")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(headline)
                    .font(.headline.weight(.bold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        case .ready(let today, let tomorrow):
            let maxLines = family == .systemLarge ? 8 : 4
            HStack(alignment: .top, spacing: 12) {
                dayColumn(today, isToday: true, paletteRawValue: model.paletteRawValue, maxLines: maxLines)
                Divider()
                dayColumn(tomorrow, isToday: false, paletteRawValue: model.paletteRawValue, maxLines: maxLines)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func dayColumn(
        _ column: TodayTomorrowPresentation.DayColumn,
        isToday: Bool,
        paletteRawValue: String,
        maxLines: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text("\(column.title) \(column.dateText)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                    .widgetAccentable()
                    .lineLimit(1)
                if let week = column.weekNumber {
                    Text("W\(week)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            switch column.state {
            case .courses:
                ForEach(column.courses.prefix(maxLines)) { course in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(WidgetCoursePalette.color(for: course.colorIndex, paletteRawValue: paletteRawValue))
                            .frame(width: 2.5, height: 14)
                        Text(course.compactPeriodLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text(course.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                }
                if column.courses.count > maxLines {
                    Text("+\(column.courses.count - maxLines) 节")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .empty:
                Text("无课")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .unsynced:
                Text("未同步")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .outsideTerm:
                Text("非教学周")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct WeekTimetableWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimetableWidgetEntry

    var body: some View {
        let model = WeekTimetablePresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: WeekTimetablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("本周课表")
                    .font(.subheadline.weight(.bold))
                if let weekNumber = model.weekNumber {
                    Text("第\(weekNumber)周")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.source == .imported {
                    Text("导入")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(model.rangeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            switch model.state {
            case .unavailable(let headline, let detail, _):
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.headline.weight(.bold))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            case .emptyWeek:
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text("本周无课").font(.headline.weight(.bold))
                    Text("已同步本周七天，均无排课安排。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            case .days(let rows):
                let maxLinesPerDay = family == .systemExtraLarge ? 3 : 2
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(rows) { row in
                        weekRowView(row, paletteRawValue: model.paletteRawValue, maxLines: maxLinesPerDay)
                        if row.id != rows.last?.id {
                            Divider()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func weekRowView(
        _ row: WeekTimetablePresentation.DayRow,
        paletteRawValue: String,
        maxLines: Int
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(row.isToday ? Color.accentColor : Color.clear)
                .frame(width: 3)
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(row.weekday)
                    .font(.caption2.weight(row.isToday ? .bold : .medium))
                    .foregroundStyle(row.isToday ? Color.accentColor : Color.secondary)
                Text(row.shortDate)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 36, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                switch row.state {
                case .courses:
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(row.courses.prefix(maxLines)) { course in
                                HStack(spacing: 4) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(WidgetCoursePalette.color(for: course.colorIndex, paletteRawValue: paletteRawValue))
                                        .frame(width: 2.5, height: 11)
                                    Text("\(course.compactPeriodLabel) \(course.name)")
                                        .font(.caption)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        if row.courses.count > maxLines {
                            Text("+\(row.courses.count - maxLines)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                case .empty:
                    Text("无课")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .unsynced:
                    Text("未同步")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .outsideTerm:
                    Text("非教学周")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}
