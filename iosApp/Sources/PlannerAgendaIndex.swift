import Foundation

@MainActor
final class PlannerAgendaIndex {
    private struct ScheduledItem {
        let item: PlannerItem
        let start: Date
        let position: Int

        static func compare(_ lhs: Self, _ rhs: Self) -> Bool {
            (lhs.start, lhs.position) < (rhs.start, rhs.position)
        }
    }

    let unscheduled: [PlannerItem]
    private let singleDay: [String: [ScheduledItem]]
    private let spans: [ScheduledItem]
    private let due: [String: [PlannerItem]]
    private let pendingScheduled: [ScheduledItem]
    private var days: [String: [PlannerItem]] = [:]
    private var lastOverdue: (day: String, items: [PlannerItem])?

    init(items: [PlannerItem]) {
        var unscheduled: [PlannerItem] = []
        var singleDay: [String: [ScheduledItem]] = [:]
        var spans: [ScheduledItem] = []
        var due: [String: [PlannerItem]] = [:]
        var pendingScheduled: [ScheduledItem] = []
        for (position, item) in items.enumerated() {
            if !item.isCompleted, let dueAt = item.todo?.dueAt {
                due[CampusClock.day(dueAt), default: []].append(item)
            }
            guard let start = item.scheduledAt else {
                unscheduled.append(item)
                continue
            }
            let scheduled = ScheduledItem(item: item, start: start, position: position)
            let startDay = CampusClock.day(start)
            if let end = item.scheduledEndAt, CampusClock.day(end) != startDay {
                spans.append(scheduled)
            } else {
                singleDay[startDay, default: []].append(scheduled)
            }
            if !item.isCompleted { pendingScheduled.append(scheduled) }
        }
        self.unscheduled = unscheduled
        self.singleDay = singleDay
        self.spans = spans
        self.due = due
        self.pendingScheduled = pendingScheduled
    }

    func items(on day: String) -> [PlannerItem] {
        if let cached = days[day] { return cached }
        guard let start = CampusClock.date(day),
              let end = CampusClock.calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let matching = (singleDay[CampusClock.day(start)] ?? []) + spans.filter {
            $0.start < end && ($0.item.scheduledEndAt ?? $0.start) > start
        }
        let items = matching.sorted(by: ScheduledItem.compare).map(\.item)
        if days.count >= 64 { days.removeAll(keepingCapacity: true) }
        days[day] = items
        return items
    }

    func overdue(before day: String) -> [PlannerItem] {
        if let lastOverdue, lastOverdue.day == day { return lastOverdue.items }
        guard let start = CampusClock.date(day) else { return [] }
        let items = pendingScheduled.filter {
            $0.item.scheduledEndAt.map { $0 <= start } ?? ($0.start < start)
        }.sorted {
            $0.start == $1.start ? $0.position < $1.position : $0.start > $1.start
        }.map(\.item)
        lastOverdue = (day, items)
        return items
    }

    func dueItems(on day: String) -> [PlannerItem] { due[day] ?? [] }
}
