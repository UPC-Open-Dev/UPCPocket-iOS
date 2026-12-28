import SwiftUI

enum CoursePalette {
    static let colorCount = WidgetCoursePalette.count
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var indices: [String: Int] = [:]

    static func index(for name: String) -> Int {
        if let cached = cacheLock.withLock({ indices[name] }) { return cached }
        let index = WidgetCoursePalette.paletteIndex(for: name)
        cacheLock.withLock {
            if indices[name] == nil, indices.count >= 256 {
                indices.removeAll(keepingCapacity: true)
            }
            indices[name] = index
        }
        return index
    }

    static func color(for course: CourseMeeting, palette: AppearancePalette) -> Color {
        WidgetCoursePalette.tile(for: index(for: course.name), paletteRawValue: palette.rawValue, dark: false).fill.color
    }
}

struct TimetableGridBlock: Identifiable, Equatable {
    let firstPeriod: Int
    var lastPeriod: Int
    var courses: [CourseMeeting]

    var id: String { courses[0].id }

    // Courses with overlapping periods share a block so every meeting stays selectable on narrow screens.
    static func make(for courses: [CourseMeeting], isImported: Bool = false) -> [TimetableGridBlock] {
        let sorted = courses.sorted {
            ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id)
        }
        return merge(sortedCourses: sorted, isImported: isImported)
    }

    static func merge(sortedCourses: [CourseMeeting], isImported: Bool) -> [TimetableGridBlock] {
        var blocks: [TimetableGridBlock] = []
        for course in sortedCourses {
            guard let visible = course.visiblePeriods(isImported: isImported) else { continue }
            if let index = blocks.indices.last, visible.lowerBound <= blocks[index].lastPeriod {
                blocks[index].lastPeriod = max(blocks[index].lastPeriod, visible.upperBound)
                blocks[index].courses.append(course)
            } else {
                blocks.append(TimetableGridBlock(firstPeriod: visible.lowerBound, lastPeriod: visible.upperBound, courses: [course]))
            }
        }
        return blocks
    }
}

struct TimetableGridMetrics: Equatable {
    let availableWidth: CGFloat
    let compact: Bool
    let axisWidth: CGFloat
    let columnWidth: CGFloat
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let horizontalInset: CGFloat
    let tileCornerRadius: CGFloat
    let dayCount: Int

    var gridHeight: CGFloat {
        CGFloat(WeekLayout.periods.count) * rowHeight
    }

    var tileWidth: CGFloat {
        max(0, columnWidth - horizontalInset * 2)
    }

    func tileHeight(span: Int) -> CGFloat {
        max(0, CGFloat(span) * rowHeight - 4)
    }

    static func resolve(
        availableWidth: CGFloat,
        dayCount: Int,
        regularAxisWidth: CGFloat = 46,
        compactRowHeight: CGFloat = 48,
        regularRowHeight: CGFloat = 56,
        compactHeaderHeight: CGFloat = 40,
        regularHeaderHeight: CGFloat = 46
    ) -> TimetableGridMetrics {
        let compact = availableWidth < 560
        let effectiveRowHeight = compact
            ? min(max(compactRowHeight, 44), 52)
            : min(max(regularRowHeight, 52), 68)
        let effectiveHeaderHeight = compact
            ? min(max(compactHeaderHeight, 36), 44)
            : min(max(regularHeaderHeight, 42), 54)
        let axisWidth = compact
            ? min(35, availableWidth / 9.2)
            : min(regularAxisWidth, availableWidth / 7.5)
        let safeDays = max(1, dayCount)
        let columnWidth = max(0, (availableWidth - axisWidth) / CGFloat(safeDays))
        return TimetableGridMetrics(
            availableWidth: availableWidth,
            compact: compact,
            axisWidth: axisWidth,
            columnWidth: columnWidth,
            rowHeight: effectiveRowHeight,
            headerHeight: effectiveHeaderHeight,
            horizontalInset: compact ? 1.0 : 2.5,
            tileCornerRadius: 8,
            dayCount: safeDays
        )
    }
}

struct TimetableDayLabel: View {
    @Environment(\.appearance) private var appearance
    let day: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(CampusClock.weekday(day))
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(CampusClock.compactDate(day))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(selected ? Color.white.opacity(0.92) : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .accessibilityElement(children: .combine)
    }
}

struct TimetableGrid: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let week: SchoolWeek
    let availableWidth: CGFloat
    let today: String
    let selectedDay: String?
    let time: (Int) -> BellTime?
    let selectDay: (String) -> Void
    let showDetails: (TimetableGridBlock) -> Void

    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .caption) private var regularAxisWidth: CGFloat = 46
    @ScaledMetric(relativeTo: .caption) private var compactRowHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .caption) private var regularRowHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .subheadline) private var compactHeaderHeight: CGFloat = 40
    @ScaledMetric(relativeTo: .subheadline) private var regularHeaderHeight: CGFloat = 46

    var body: some View {
        let metrics = TimetableGridMetrics.resolve(
            availableWidth: availableWidth,
            dayCount: week.days.count,
            regularAxisWidth: regularAxisWidth,
            compactRowHeight: compactRowHeight,
            regularRowHeight: regularRowHeight,
            compactHeaderHeight: compactHeaderHeight,
            regularHeaderHeight: regularHeaderHeight
        )
        let blocksByDay = week.gridBlocks
        return HStack(alignment: .top, spacing: 0) {
            axis(width: metrics.axisWidth, rowHeight: metrics.rowHeight, headerHeight: metrics.headerHeight)
            HStack(alignment: .top, spacing: 0) {
                // The seven column slots survive a week change. Their dates and actions still update.
                ForEach(Array(week.days.enumerated()), id: \.offset) { _, day in
                    dayColumn(
                        day,
                        blocks: blocksByDay[day] ?? [],
                        metrics: metrics
                    )
                }
            }
            .background {
                gridCanvas(metrics: metrics)
            }
        }
        .frame(width: availableWidth)
        .background(Color.clear, in: PocketStyle.continuous(PocketStyle.Radius.nested))
        .clipShape(PocketStyle.continuous(PocketStyle.Radius.nested))
    }

    private func axis(width: CGFloat, rowHeight: CGFloat, headerHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: headerHeight)
                .accessibilityHidden(true)
            ForEach(WeekLayout.periods, id: \.self) { period in
                let bellTime = time(period)
                VStack(spacing: 1) {
                    Text("\(period)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(bellTime?.startsAt ?? "")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(bellTime?.endsAt ?? "")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary.opacity(0.84))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第 \(period) 节，\(bellTime?.label ?? "时间待确认")")
                .accessibilityIdentifier("timetable.period.\(period)")
            }
        }
        .frame(width: width)
    }

    private func dayColumn(
        _ day: String,
        blocks: [TimetableGridBlock],
        metrics: TimetableGridMetrics
    ) -> some View {
        let selected = selectedDay == day
        return VStack(spacing: 0) {
            Button {
                selectDay(day)
            } label: {
                TimetableDayLabel(day: day, selected: selected || day == today)
                    .frame(maxWidth: .infinity)
                    .frame(height: metrics.headerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("查看这一天的个人日程")
            .accessibilityIdentifier("timetable.day.\(day)")

            TimetableColumnLayout(
                columnWidth: metrics.columnWidth,
                gridHeight: metrics.gridHeight,
                rowHeight: metrics.rowHeight,
                horizontalInset: metrics.horizontalInset
            ) {
                // Merged ranges cannot overlap within a day. Preserve the slot across weeks.
                ForEach(blocks, id: \.firstPeriod) { block in
                    courseButton(block, metrics: metrics)
                        .layoutValue(key: TimetablePeriodRangeKey.self, value: block.firstPeriod...block.lastPeriod)
                }
            }
            .frame(width: metrics.columnWidth, height: metrics.gridHeight, alignment: .topLeading)
        }
        .frame(width: metrics.columnWidth)
    }

    private func gridCanvas(metrics: TimetableGridMetrics) -> some View {
        let accent = appearance.resolvedAccentColor
        let selectionFill = appearance.resolvedSelectionColor
        let days = week.days
        let totalWidth = metrics.columnWidth * CGFloat(days.count)
        let headerHeight = metrics.headerHeight
        let gridHeight = metrics.gridHeight
        let columnWidth = metrics.columnWidth
        let rowHeight = metrics.rowHeight
        return Canvas { context, _ in
            let bodyRect = CGRect(x: 0, y: headerHeight, width: totalWidth, height: gridHeight)
            let bodyPath = RoundedRectangle(cornerRadius: metrics.tileCornerRadius, style: .continuous).path(in: bodyRect)
            context.fill(bodyPath, with: .color(Color.primary.opacity(scheme == .dark ? 0.045 : 0.055)))

            for (dayIndex, day) in days.enumerated() {
                let x = CGFloat(dayIndex) * columnWidth
                if selectedDay == day || day == today {
                    let columnRect = CGRect(x: x, y: headerHeight, width: columnWidth, height: gridHeight)
                    context.fill(Path(columnRect), with: .color(accent.opacity(scheme == .dark ? 0.10 : 0.07)))
                    let headerRect = CGRect(
                        x: x + 1.5,
                        y: 2,
                        width: max(0, columnWidth - 3),
                        height: max(0, headerHeight - 4)
                    )
                    let headerPath = RoundedRectangle(cornerRadius: metrics.tileCornerRadius, style: .continuous).path(in: headerRect)
                    context.fill(headerPath, with: .color(selectionFill.opacity(selectedDay == day ? 0.92 : 0.72)))
                }
            }

            let hLineColor = scheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.55)
            for periodIndex in 1..<WeekLayout.periods.count {
                let y = headerHeight + CGFloat(periodIndex) * rowHeight
                context.fill(Path(CGRect(x: 0, y: y, width: totalWidth, height: 0.75)), with: .color(hLineColor))
            }

            let vLineColor = scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.75)
            for dayIndex in days.indices where dayIndex > 0 {
                let x = CGFloat(dayIndex) * columnWidth
                context.fill(Path(CGRect(x: x, y: headerHeight, width: 0.85, height: gridHeight)), with: .color(vLineColor))
            }
        }
        .frame(width: totalWidth, height: headerHeight + gridHeight)
        .accessibilityHidden(true)
    }

    private func courseButton(_ block: TimetableGridBlock, metrics: TimetableGridMetrics) -> some View {
        let totalWidth = metrics.tileWidth
        let height = metrics.tileHeight(span: block.lastPeriod - block.firstPeriod + 1)
        let shape = PocketStyle.continuous(metrics.tileCornerRadius)
        return Button {
            showDetails(block)
        } label: {
            if block.courses.count == 1, let course = block.courses.first {
                courseTile(course, width: totalWidth, height: height, metrics: metrics, compact: metrics.compact, extraCount: 0)
            } else {
                HStack(spacing: 1.5) {
                    let shown = Array(block.courses.prefix(2))
                    let extra = max(0, block.courses.count - shown.count)
                    let tileWidth = max(0, (totalWidth - 1.5 * CGFloat(max(0, shown.count - 1))) / CGFloat(max(1, shown.count)))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, course in
                        courseTile(
                            course,
                            width: tileWidth,
                            height: height,
                            metrics: metrics,
                            compact: true,
                            extraCount: index == shown.count - 1 ? extra : 0
                        )
                    }
                }
                .frame(width: totalWidth, height: height, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .contentShape(shape)
        .accessibilityLabel(block.courses.count == 1
            ? "\(block.courses[0].name)\(block.courses[0].isCustom ? "，自建课程" : "")，\(block.courses[0].periods)"
            : "第 \(block.firstPeriod) 至 \(block.lastPeriod) 节，共 \(block.courses.count) 门课程")
    }

    private func courseTile(
        _ course: CourseMeeting,
        width: CGFloat,
        height: CGFloat,
        metrics: TimetableGridMetrics,
        compact: Bool,
        extraCount: Int
    ) -> some View {
        let tile = WidgetCoursePalette.tile(
            for: CoursePalette.index(for: course.name),
            paletteRawValue: appearance.palette.rawValue,
            dark: false
        )
        let fill = tile.fill.color
        let ink = tile.text.color
        let startBell = time(course.firstPeriod)?.startsAt
        let endBell = time(course.lastPeriod)?.endsAt
        let span = course.lastPeriod - course.firstPeriod + 1
        let shape = PocketStyle.continuous(metrics.tileCornerRadius)
        return VStack(spacing: span >= 2 ? 3 : 1.5) {
            if course.isCustom {
                Text("自定义")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.85))
                    .lineLimit(1)
            }
            Text(course.name)
                .font((compact ? Font.system(size: 10.5) : .caption).weight(.semibold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .lineLimit(span >= 3 ? 3 : 2)
                .minimumScaleFactor(0.82)
            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ink)
            } else {
                if let startBell, let endBell, span >= 2 {
                    Text("\(startBell)\n\(endBell)")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.84))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                } else if let startBell {
                    Text(startBell)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.84))
                        .lineLimit(1)
                }
                if let location = course.location, !location.isEmpty, height >= metrics.rowHeight {
                    Text(location)
                        .font(.system(size: 9))
                        .foregroundStyle(ink.opacity(0.82))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)
                }
            }
        }
        .padding(.horizontal, compact ? 2.5 : 4)
        .padding(.vertical, 4)
        .frame(width: max(0, width), height: height, alignment: .center)
        .background(fill, in: shape)
        .overlay {
            if course.isCustom {
                shape.strokeBorder(
                    ink.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                )
                .allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).allowsHitTesting(false)
    }
}

struct TimetablePeriodRangeKey: LayoutValueKey {
    static let defaultValue = 1...1
}

struct TimetableColumnLayout: Layout {
    let columnWidth: CGFloat
    let gridHeight: CGFloat
    let rowHeight: CGFloat
    let horizontalInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: columnWidth, height: gridHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let itemWidth = max(0, columnWidth - horizontalInset * 2)
        for subview in subviews {
            let periods = subview[TimetablePeriodRangeKey.self]
            let y = bounds.minY + CGFloat(periods.lowerBound - 1) * rowHeight + 2
            let height = CGFloat(periods.count) * rowHeight - 4
            subview.place(
                at: CGPoint(x: bounds.minX + horizontalInset, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: itemWidth, height: height)
            )
        }
    }
}
