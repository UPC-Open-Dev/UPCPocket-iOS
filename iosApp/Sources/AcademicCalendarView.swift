import SwiftUI

struct AcademicCalendarView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.dynamicTypeSize) private var typeSize
    let open: (URL) -> Void

    private let data = AcademicCalendarData.bundled
    private let calendar = CampusClock.calendar
    @State private var selected = CampusClock.calendar.startOfDay(for: .now)
    @State private var group = "all"
    @State private var month = CampusClock.calendar.startOfDay(for: .now)

    private struct MonthGrid {
        let weeks: [[Date]]
        let milestones: [Date: [AcademicCalendarEvent]]
    }

    @State private var monthGrid: MonthGrid?

    init(open: @escaping (URL) -> Void) {
        self.open = open
        let today = CampusClock.calendar.startOfDay(for: .now)
        _monthGrid = State(initialValue: AcademicCalendarData.bundled.map { Self.makeMonthGrid(month: today, data: $0) })
    }

    var body: some View {
        PageScroll(maxWidth: 760) {
            if let data {
                LazyVStack(alignment: .leading, spacing: 14) {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("\(data.academicYear) 学年").font(.headline)
                            phasePicker(data)
                            calendarGrid(data)
                            selectedDetails(data)
                        }
                    }
                    milestones(data)
                    references(data)
                }
                .onAppear {
                    if !canShow(month: month, data: data), let first = data.terms.first {
                        select(first.start)
                    }
                }
                .onChange(of: month) { _, newMonth in
                    monthGrid = Self.makeMonthGrid(month: newMonth, data: data)
                }
            } else {
                StatePanel(title: "校历无法读取", detail: "随包校历资料不可用。", icon: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("校历")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func phasePicker(_ data: AcademicCalendarData) -> some View {
        Picker("学年阶段", selection: $group) {
            Text("全部阶段").tag("all")
            ForEach(data.terms) { Text($0.shortTitle).tag($0.id) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("academicCalendar.phase")
        .onChange(of: group) { _, id in
            if let term = data.terms.first(where: { $0.id == id }) { select(term.start) }
        }
    }

    private static func makeMonthGrid(month: Date, data: AcademicCalendarData) -> MonthGrid {
        let weeks = AcademicCalendarData.weeks(in: month)
        let milestones = Dictionary(weeks.flatMap { $0 }.map {
            ($0, data.events(on: $0).filter(\.milestone))
        }, uniquingKeysWith: { first, _ in first })
        return MonthGrid(weeks: weeks, milestones: milestones)
    }

    private func calendarGrid(_ data: AcademicCalendarData) -> some View {
        let columns = [GridItem(.fixed(typeSize.isAccessibilitySize ? 48 : 32), spacing: 3)]
            + Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3), count: 7)
        let parts = calendar.dateComponents([.year, .month], from: month)
        let monthTitle = "\(parts.year ?? 0)年\(parts.month ?? 0)月"
        let grid = monthGrid ?? Self.makeMonthGrid(month: month, data: data)
        return VStack(spacing: 8) {
            HStack {
                monthButton(-1, data: data)
                Text(monthTitle)
                    .font(.headline)
                    .accessibilityIdentifier("academicCalendar.month")
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity)
                monthButton(1, data: data)
            }
            LazyVGrid(columns: columns, spacing: 4) {
                Text("周次")
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) {
                    Text($0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                ForEach(grid.weeks, id: \.self) { dates in
                    Text(dates.first.flatMap { data.weekLabel(on: $0) } ?? "—")
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    ForEach(dates, id: \.self) { day in
                        if calendar.isDate(day, equalTo: month, toGranularity: .month) {
                            dayCell(day, markers: grid.milestones[day] ?? [])
                        } else {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }

    private func monthButton(_ delta: Int, data: AcademicCalendarData) -> some View {
        let next = calendar.date(byAdding: .month, value: delta, to: month)
        let enabled = next.map { canShow(month: $0, data: data) } ?? false
        return Button {
            if let next, let start = calendar.dateInterval(of: .month, for: next)?.start { select(start) }
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .frame(minWidth: 44, minHeight: 44)
        }
        .pocketSecondaryButton()
        .disabled(!enabled)
        .accessibilityLabel(delta < 0 ? "上个月" : "下个月")
    }

    private func dayCell(_ day: Date, markers: [AcademicCalendarEvent]) -> some View {
        let marker = markers.first { $0.category == "exam" }
            ?? markers.first { $0.suspendClasses } ?? markers.first
        let tint = marker.map(eventTint) ?? appearance.resolvedAccentColor
        let chosen = day == selected
        let shape = PocketStyle.continuous(PocketStyle.Radius.nested)
        return Button {
            selected = day
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    Text("\(calendar.component(.day, from: day))")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .foregroundStyle(.primary)
                }
                .background(chosen ? appearance.resolvedAccentColor.opacity(0.25) : (marker == nil ? Color.primary.opacity(0.04) : tint.opacity(0.12)), in: shape)
                .overlay {
                    if chosen || marker != nil {
                        shape.strokeBorder(tint, lineWidth: chosen ? 2 : 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CampusClock.longDate(CampusClock.day(day)))
        .accessibilityValue(markers.map(\.title).joined(separator: "、"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func selectedDetails(_ data: AcademicCalendarData) -> some View {
        let events = data.events(on: selected).filter { $0.category != "term" }
        return VStack(alignment: .leading, spacing: 6) {
            Text(CampusClock.longDate(CampusClock.day(selected))).font(.headline)
                .accessibilityIdentifier("academicCalendar.selectedDay")
            if let term = data.term(on: selected), let week = data.weekLabel(on: selected) {
                Text("\(term.title) · \(week)").font(.subheadline)
            }
            if events.isEmpty {
                Text("当天无专项安排").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                    eventText(event)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func milestones(_ data: AcademicCalendarData) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("关键时间节点").font(.headline)
                ForEach(Array(data.milestones(group: group).enumerated()), id: \.offset) { _, event in
                    Button {
                        select(event.start)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            eventText(event)
                            Text(dateRange(event)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(eventTint(event).opacity(0.10), in: PocketStyle.continuous(PocketStyle.Radius.nested))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func eventText(_ event: AcademicCalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(event.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            if !event.audience.isEmpty || event.suspendClasses {
                Text([event.audience, event.suspendClasses ? "停课" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func references(_ data: AcademicCalendarData) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                DisclosureGroup("作息节次表") {
                    ForEach(data.classSchedule) { period in
                        LabeledContent("第 \(period.period) 节 · \(period.session)", value: "\(period.start)–\(period.end)")
                            .font(.subheadline)
                            .padding(.top, 4)
                    }
                }
                DisclosureGroup("学期备注") {
                    ForEach(Array(data.notes.enumerated()), id: \.offset) { _, note in
                        if let term = data.terms.first(where: { $0.id == note.termId }) {
                            Text(term.title).font(.subheadline.weight(.medium)).padding(.top, 6)
                        }
                        Text(note.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text(data.audience).font(.footnote).foregroundStyle(.secondary)
                Button("教务处校历原文") { open(data.officialUrl) }.pocketSecondaryButton()
                Button("教务处校历列表") { open(data.officialListUrl) }.pocketSecondaryButton()
            }
        }
    }

    private func select(_ day: Date) {
        month = day
        selected = day
    }

    private func canShow(month: Date, data: AcademicCalendarData) -> Bool {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let first = data.events.map(\.start).min(), let last = data.events.map(\.end).max() else { return false }
        return interval.start <= last && first < interval.end
    }

    private func dateRange(_ event: AcademicCalendarEvent) -> String {
        let start = CampusClock.day(event.start)
        return event.start == event.end ? start : "\(start) 至 \(CampusClock.day(event.end))"
    }

    private func eventTint(_ event: AcademicCalendarEvent) -> Color {
        switch event.category {
        case "exam": .purple
        case "holiday": .orange
        case "registration", "training", "orientation": .teal
        default: appearance.resolvedAccentColor
        }
    }
}
