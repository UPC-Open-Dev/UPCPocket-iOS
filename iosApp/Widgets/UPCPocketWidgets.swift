import AppIntents
import SwiftUI
import WidgetKit

struct TimetableWidgetEntry: TimelineEntry {
    let date: Date
    let payload: TimetableWidgetPayload?
    var weekOffset = 0
}

struct TimetableWidgetTimelineProvider: TimelineProvider {
    private let store = TimetableWidgetStore()
    var loadsWeekOffset = false

    func placeholder(in context: Context) -> TimetableWidgetEntry {
        TimetableWidgetEntry(date: .now, payload: Self.placeholderPayload(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (TimetableWidgetEntry) -> Void) {
        let now = Date.now
        let payload = store.load() ?? (context.isPreview ? Self.placeholderPayload(now: now) : nil)
        let offset = loadsWeekOffset && !context.isPreview ? TimetableWeekOffsetStore().load()?.offset(on: WidgetCampusClock.day(now)) : nil
        completion(TimetableWidgetEntry(date: now, payload: payload, weekOffset: offset ?? 0))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimetableWidgetEntry>) -> Void) {
        let now = Date.now
        let payload = store.load()
        let schedule = TimetableWidgetTimeline.entryDates(for: payload, from: now)
        let selection = loadsWeekOffset ? TimetableWeekOffsetStore().load() : nil
        let entries = schedule.entries.map {
            TimetableWidgetEntry(date: $0, payload: payload, weekOffset: selection?.offset(on: WidgetCampusClock.day($0)) ?? 0)
        }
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
        .description("显示今日课程与本机日程、待办。")
        .supportedFamilies(PocketWidget.today.families)
    }
}

struct TodayTomorrowTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TimetableWidgetKind.todayTomorrow, provider: TimetableWidgetTimelineProvider()) { entry in
            TodayTomorrowWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.todayTomorrow.title)
        .description("同屏显示今明两天的课程、日程与待办。")
        .supportedFamilies(PocketWidget.todayTomorrow.families)
    }
}

struct WeekTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TimetableWidgetKind.week, provider: TimetableWidgetTimelineProvider(loadsWeekOffset: true)) { entry in
            WeekTimetableWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.week.title)
        .description("查看七天的课程、日程与待办，可切换前后两周。")
        .supportedFamilies(PocketWidget.week.families)
    }
}

private struct TodayTimetableWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimetableWidgetEntry

    var body: some View {
        let desktop = family != .accessoryInline && family != .accessoryRectangular
        let model = TodayTimetablePresentation.build(from: entry.payload, now: entry.date, includeAgenda: desktop)
        content(model)
            .privacySensitive()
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
        case .agenda:
            Label("今日有本机安排", systemImage: "calendar")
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
            case .agenda:
                Text("今日有本机安排").font(.headline)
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
            mainCourseBlock(model)
            if let item = model.sideAgenda.first {
                WidgetAgendaLine(item: item, date: entry.date)
            }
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
                    mainCourseBlock(model)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                let sideItems = TimetableWidgetItem.visible(courses: model.sideCourses, agenda: model.sideAgenda, limit: 3)
                if !sideItems.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.sideAgenda.isEmpty ? model.sideHeader : "今日安排")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(sideItems) { item in
                            TimetableWidgetItemLine(item: item, palette: model.paletteRawValue, date: entry.date)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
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
        case .agenda:
            Text("本机安排").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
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
    private func mainCourseBlock(_ model: TodayTimetablePresentation) -> some View {
        switch model.mode {
        case .inProgress(let course, let remaining, let endDate):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                HStack(spacing: 4) {
                    Text(course.timeLabel ?? course.periodLabel)
                        .font(.caption.monospacedDigit())
                    Text("·")
                        .font(.caption)
                    if endDate > entry.date {
                        Text("剩 \(remaining) 分")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                }
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        case .upcoming(let course, _):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                Text(course.timeLabel ?? course.periodLabel)
                    .font(.caption.monospacedDigit())
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        case .unknownTime(let course):
            courseHeadline(course, paletteRawValue: model.paletteRawValue) {
                Text(course.periodLabel)
                    .font(.caption)
                if let loc = nonEmpty(course.location) {
                    Text(loc)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        case .agenda(let item):
            VStack(alignment: .leading, spacing: 3) {
                Label(item.label(at: entry.date), systemImage: item.isTodo ? "checklist" : "calendar")
                    .font(.caption.weight(.semibold))
                Text(item.title).font(.headline).lineLimit(2)
                Text(item.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        case .ended(let last):
            courseHeadline(last, paletteRawValue: model.paletteRawValue) {
                Text("今日课程已结束 · \(last.timeLabel ?? last.periodLabel)")
                    .font(.caption)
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
        WidgetCourseTile(index: course.colorIndex, palette: paletteRawValue) {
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
            .privacySensitive()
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
            let items = TimetableWidgetItem.visible(courses: column.courses, agenda: column.agenda, limit: maxLines)
            if items.isEmpty {
                TimetableDayStatusLabel(state: column.state)
            } else {
                ForEach(items) { item in
                    TimetableWidgetItemLine(item: item, palette: paletteRawValue, date: entry.date)
                }
                let hidden = column.courses.count + column.agenda.count - items.count
                if hidden > 0 {
                    Text("+\(hidden)").font(.caption2).foregroundStyle(.secondary)
                }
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
        let model = WeekTimetablePresentation.build(from: entry.payload, now: entry.date, offset: entry.weekOffset)
        content(model)
            .privacySensitive()
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: WeekTimetablePresentation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(model.offset == 0 ? "本周课表" : "课表")
                    .font(.subheadline.weight(.bold))
                if let weekNumber = model.weekNumber {
                    Text("第\(weekNumber)周")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.rangeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if entry.payload != nil {
                    weekButton(.previous, icon: "chevron.left", title: "上一周")
                        .disabled(model.offset == -2)
                    if model.offset != 0 {
                        weekButton(.reset, icon: "arrow.uturn.backward", title: "回到本周")
                    }
                    weekButton(.next, icon: "chevron.right", title: "下一周")
                        .disabled(model.offset == 2)
                }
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
                    Text(model.offset == 0 ? "本周无课" : "该周无课").font(.headline.weight(.bold))
                    Text("已同步七天，均无排课安排。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            case .days(let rows):
                let maxLinesPerDay = family == .systemExtraLarge ? 3 : 2
                VStack(alignment: .leading, spacing: 3) {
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

    private func weekButton(_ shift: TimetableWeekShift, icon: String, title: String) -> some View {
        Button(intent: TimetableWeekShiftIntent(shift)) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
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

            let items = TimetableWidgetItem.visible(courses: row.courses, agenda: row.agenda, limit: maxLines)
            if items.isEmpty {
                TimetableDayStatusLabel(state: row.state)
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 4) {
                    ForEach(items) { item in
                        TimetableWidgetItemLine(item: item, palette: paletteRawValue, date: entry.date)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    let hidden = row.courses.count + row.agenda.count - items.count
                    if hidden > 0 {
                        Text("+\(hidden)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WidgetCourseTile<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let index: Int
    let palette: String
    @ViewBuilder var content: Content

    var body: some View {
        let tile = WidgetCoursePalette.tile(for: index, paletteRawValue: palette, dark: scheme == .dark)
        // Accented and vibrant modes supply their own foreground and background treatment.
        let fullColor = renderingMode == .fullColor
        content
            .foregroundStyle(fullColor ? tile.text.color : Color.primary)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fullColor ? tile.fill.color : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                if !fullColor {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.30))
                }
            }
    }
}

private struct WidgetAgendaLine: View {
    let item: TimetableWidgetAgendaItem
    let date: Date

    var body: some View {
        let icon = item.isOverdue(at: date) ? "exclamationmark.circle" : (item.isTodo ? "checklist" : "calendar")
        HStack(spacing: 3) {
            Image(systemName: icon)
                .accessibilityHidden(true)
            Text(item.timeLabel).monospacedDigit().fixedSize()
            Text(item.title).fontWeight(.medium).lineLimit(1)
        }
        .font(.caption2)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.label(at: date))，\(item.timeLabel)，\(item.title)")
    }
}

private struct TimetableWidgetItemLine: View {
    let item: TimetableWidgetItem
    let palette: String
    let date: Date

    var body: some View {
        switch item {
        case .course(let course):
            WidgetCourseTile(index: course.colorIndex, palette: palette) {
                HStack(spacing: 4) {
                    Text(course.compactPeriodLabel).monospacedDigit().fixedSize()
                    Text(course.name).fontWeight(.semibold).lineLimit(1)
                }
                .font(.caption2)
            }
        case .agenda(let item):
            WidgetAgendaLine(item: item, date: date)
        }
    }
}

private struct TimetableDayStatusLabel: View {
    let state: TimetableWidgetDayState

    var body: some View {
        let text = switch state {
        case .courses, .empty: "无课"
        case .unsynced: "未同步"
        case .outsideTerm: "非教学周"
        }
        Text(text).font(.caption2).foregroundStyle(.secondary)
    }
}

private func nonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}
