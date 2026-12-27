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
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(CampusClock.shortDate(day))
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .foregroundStyle(selected ? appearance.resolvedAccentColor : Color.primary)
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
    @ScaledMetric(relativeTo: .caption) private var regularAxisWidth: CGFloat = 47
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight: CGFloat = 54

    var body: some View {
        let compact = availableWidth < 560
        let axisWidth = min(compact ? 33 : regularAxisWidth, availableWidth / 8)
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
        .overlay { PocketStyle.continuous(PocketStyle.Radius.nested).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
    }

    private func axis(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("节次")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(height: headerHeight)
            ForEach(WeekLayout.periods, id: \.self) { period in
                let bellTime = time(period)
                VStack(spacing: 3) {
                    Text("\(period)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(bellTime?.startsAt ?? "待定")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                }
                .frame(maxWidth: .infinity)
                .frame(height: rowHeight)
                .overlay(alignment: .top) { separator }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第 \(period) 节，\(bellTime?.label ?? "时间待确认")")
                .accessibilityIdentifier("timetable.period.\(period)")
            }
        }
        .frame(width: width)
        .background(appearance.resolvedAccentColor.opacity(0.06))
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
                horizontalInset: compact ? 1 : 3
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
        let days = week.days
        return Canvas { context, size in
            for (dayIndex, day) in days.enumerated() {
                let opacity = selectedDay == day ? 0.19 : (day == today ? 0.07 : 0)
                if opacity > 0 {
                    let rect = CGRect(x: CGFloat(dayIndex) * columnWidth, y: 0, width: columnWidth, height: headerHeight)
                    context.fill(Path(rect), with: .color(accent.opacity(opacity)))
                }
            }
            let stripeColor = accent.opacity(0.025)
            let lineColor = Color.primary.opacity(0.07)
            for (index, period) in WeekLayout.periods.enumerated() {
                let y = headerHeight + CGFloat(index) * rowHeight
                if period.isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: rowHeight)), with: .color(stripeColor))
                }
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(lineColor))
            }
            for dayIndex in days.indices {
                let x = CGFloat(dayIndex) * columnWidth
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(lineColor))
            }
        }
        .frame(width: columnWidth * CGFloat(days.count), height: headerHeight + gridHeight)
        .accessibilityHidden(true)
    }

    private func courseButton(_ block: TimetableGridBlock, width: CGFloat, compact: Bool) -> some View {
        let totalWidth = max(0, width - (compact ? 2 : 6))
        let height = CGFloat(block.lastPeriod - block.firstPeriod + 1) * rowHeight - 4
        let shape = PocketStyle.continuous(compact ? 6 : PocketStyle.Radius.nested)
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
        let color = CoursePalette.color(for: course, palette: appearance.palette)
        let shape = PocketStyle.continuous(compact ? 6 : PocketStyle.Radius.nested)
        return VStack(alignment: .leading, spacing: 2) {
            if course.isCustom {
                Text("自定义")
                    .font(.system(size: compact ? 8 : 9, weight: .semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            Text(course.name)
                .font((compact ? Font.caption2 : .caption).weight(.semibold))
                .minimumScaleFactor(0.8)
                .foregroundStyle(.primary)
                .lineLimit(height >= rowHeight * 2 ? 3 : 2)
            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
            } else if let location = course.location, height >= rowHeight, !compact {
                Text(location).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal, compact ? 2.5 : 5)
        .frame(width: max(0, width), height: height, alignment: .leading)
        .background(color.opacity(scheme == .dark ? 0.32 : 0.19), in: shape)
        .overlay(alignment: .leading) {
            Capsule().fill(color).frame(width: 2).padding(.vertical, 5).allowsHitTesting(false)
        }
        .overlay {
            if course.isCustom {
                shape.strokeBorder(
                    color.opacity(0.65),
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
