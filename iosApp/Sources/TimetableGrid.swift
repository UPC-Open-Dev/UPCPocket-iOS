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

struct TimetableDayLabel: View {
    @Environment(\.appearance) private var appearance
    let day: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(CampusClock.weekday(day))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(CampusClock.shortDate(day))
                .font(.caption2.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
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
    @ScaledMetric(relativeTo: .caption) private var regularAxisWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 62
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = 52

    var body: some View {
        let compact = availableWidth < 560
        let axisWidth = min(compact ? 38 : regularAxisWidth, availableWidth / 7.5)
        let columnWidth = (availableWidth - axisWidth) / CGFloat(max(1, week.days.count))
        let gridHeight = CGFloat(WeekLayout.periods.count) * rowHeight
        let blocksByDay = week.gridBlocks
        return HStack(alignment: .top, spacing: 0) {
            axis(width: axisWidth)
            HStack(alignment: .top, spacing: 0) {
                // The seven column slots survive a week change. Their dates and actions still update.
                ForEach(Array(week.days.enumerated()), id: \.offset) { _, day in
                    dayColumn(
                        day,
                        blocks: blocksByDay[day] ?? [],
                        width: columnWidth,
                        gridHeight: gridHeight,
                        compact: compact
                    )
                }
            }
            .background {
                gridCanvas(columnWidth: columnWidth, gridHeight: gridHeight)
            }
        }
        .frame(width: availableWidth)
        .background(Color.clear, in: PocketStyle.continuous(PocketStyle.Radius.nested))
        .clipShape(PocketStyle.continuous(PocketStyle.Radius.nested))
    }

    private func axis(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: headerHeight)
                .accessibilityHidden(true)
            ForEach(WeekLayout.periods, id: \.self) { period in
                let bellTime = time(period)
                VStack(spacing: 1.5) {
                    Text("\(period)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(bellTime?.startsAt ?? "")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(bellTime?.endsAt ?? "")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary.opacity(0.82))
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
        width: CGFloat,
        gridHeight: CGFloat,
        compact: Bool
    ) -> some View {
        let selected = selectedDay == day
        return VStack(spacing: 0) {
            Button {
                selectDay(day)
            } label: {
                TimetableDayLabel(day: day, selected: selected || day == today)
                    .frame(maxWidth: .infinity)
                    .frame(height: headerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("查看这一天的个人日程")
            .accessibilityIdentifier("timetable.day.\(day)")

            TimetableColumnLayout(
                columnWidth: width,
                gridHeight: gridHeight,
                rowHeight: rowHeight,
                horizontalInset: compact ? 1.5 : 3
            ) {
                // Merged ranges cannot overlap within a day. Preserve the slot across weeks.
                ForEach(blocks, id: \.firstPeriod) { block in
                    courseButton(block, width: width, compact: compact)
                        .layoutValue(key: TimetablePeriodRangeKey.self, value: block.firstPeriod...block.lastPeriod)
                }
            }
            .frame(width: width, height: gridHeight, alignment: .topLeading)
        }
        .frame(width: width)
    }

    private func gridCanvas(columnWidth: CGFloat, gridHeight: CGFloat) -> some View {
        let accent = appearance.resolvedAccentColor
        let selectionFill = appearance.resolvedSelectionColor
        let days = week.days
        return Canvas { context, size in
            for (dayIndex, day) in days.enumerated() {
                let x = CGFloat(dayIndex) * columnWidth
                if selectedDay == day || day == today {
                    let columnRect = CGRect(x: x, y: headerHeight, width: columnWidth, height: gridHeight)
                    context.fill(Path(columnRect), with: .color(accent.opacity(0.06)))
                    let headerRect = CGRect(x: x, y: 0, width: columnWidth, height: headerHeight)
                    let headerPath = UnevenRoundedRectangle(
                        topLeadingRadius: 10,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 10,
                        style: .continuous
                    ).path(in: headerRect)
                    context.fill(headerPath, with: .color(selectionFill.opacity(selectedDay == day ? 0.92 : 0.72)))
                }
            }
            let lineColor = Color.primary.opacity(scheme == .dark ? 0.08 : 0.06)
            for dayIndex in days.indices where dayIndex > 0 {
                let x = CGFloat(dayIndex) * columnWidth
                context.fill(Path(CGRect(x: x, y: headerHeight, width: 0.75, height: gridHeight)), with: .color(lineColor))
            }
        }
        .frame(width: columnWidth * CGFloat(days.count), height: headerHeight + gridHeight)
        .accessibilityHidden(true)
    }

    private func courseButton(_ block: TimetableGridBlock, width: CGFloat, compact: Bool) -> some View {
        let totalWidth = max(0, width - (compact ? 3 : 6))
        let height = CGFloat(block.lastPeriod - block.firstPeriod + 1) * rowHeight - 4
        let shape = PocketStyle.continuous(10)
        return Button {
            showDetails(block)
        } label: {
            if block.courses.count == 1, let course = block.courses.first {
                courseTile(course, width: totalWidth, height: height, compact: compact, extraCount: 0)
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
        let shape = PocketStyle.continuous(10)
        return VStack(spacing: 4) {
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
                .lineLimit(span >= 2 ? 3 : 2)
                .minimumScaleFactor(0.78)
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
                        .minimumScaleFactor(0.75)
                } else if let startBell {
                    Text(startBell)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(ink.opacity(0.84))
                        .lineLimit(1)
                }
                if let location = course.location, !location.isEmpty, height >= rowHeight {
                    Text(location)
                        .font(.system(size: 9))
                        .foregroundStyle(ink.opacity(0.82))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                }
            }
        }
        .padding(.horizontal, compact ? 2 : 4)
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
