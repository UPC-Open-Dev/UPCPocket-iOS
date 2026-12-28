import Foundation

enum ClassroomPeriodGroup: String, CaseIterable, Identifiable {
    case morning
    case afternoon
    case evening

    var id: Self { self }

    var label: String {
        switch self {
        case .morning: "上午"
        case .afternoon: "下午"
        case .evening: "晚上"
        }
    }

    var periods: Set<Int> {
        switch self {
        case .morning: [1, 2, 3, 4, 5]
        case .afternoon: [6, 7, 8, 9]
        case .evening: [10, 11, 12, 13]
        }
    }

    var rangeLabel: String {
        let minPeriod = periods.min() ?? 1
        let maxPeriod = periods.max() ?? 1
        return "\(minPeriod)–\(maxPeriod)"
    }
}

enum ClassroomQueryMode: Equatable {
    case preset
    case custom
}

enum ClassroomGroupSelectionState: Equatable {
    case none
    case partial
    case all
}

enum ZhuoyueWingFilter: String, CaseIterable, Identifiable {
    case all
    case a
    case b

    var id: Self { self }

    var label: String {
        switch self {
        case .all: "全部"
        case .a: "卓越 A"
        case .b: "卓越 B"
        }
    }

    private var wingLetter: String? {
        switch self {
        case .all: nil
        case .a: "A"
        case .b: "B"
        }
    }

    func matches(_ room: AvailableClassroom) -> Bool {
        guard let wingLetter else { return true }
        guard room.building == "卓越教学楼" else { return false }
        let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: "^卓越\\s*\(wingLetter)\\s*\\d", options: .regularExpression) != nil
    }
}

struct BuildingRoomGroup: Identifiable, Equatable {
    var id: String { building }
    let building: String
    let rooms: [AvailableClassroom]
    let freeCount: Int
    let totalCount: Int
}

enum ClassroomPresentation {
    struct RoomDisplayTitle: Equatable {
        let code: String
        let note: String?
    }

    static func splitRoomTitle(name: String, building: String) -> RoomDisplayTitle {
        var cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if building == "卓越教学楼", cleaned.hasPrefix("卓越") {
            cleaned = String(cleaned.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return RoomDisplayTitle(code: name, note: nil) }

        // Rule A: parenthetical trailing note, e.g. "A234 (空闲时段为有声自习室)" or "A234（...）".
        if let groups = captureGroups(in: cleaned, pattern: #"^(.*?)\s*[(（]([^)）]+)[)）]\s*$"#) {
            let prefix = groups[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty, !inner.isEmpty {
                return RoomDisplayTitle(code: prefix, note: inner)
            }
        }

        // Rule B: whitespace-separated trailing non-numeric note after a code containing digits.
        if let groups = captureGroups(in: cleaned, pattern: #"^(.+?\d[A-Za-z0-9-]*)\s+([^\d\s][^\d]*)$"#) {
            let head = groups[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty, !tail.isEmpty {
                return RoomDisplayTitle(code: head, note: tail)
            }
        }

        // Rule C: wing+digits code directly followed by CJK note with no whitespace.
        if let groups = captureGroups(in: cleaned, pattern: #"^([A-Za-z]+\d+[A-Za-z0-9-]*)([\u4E00-\u9FFF][^\d]*)$"#) {
            let head = groups[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty, !tail.isEmpty {
                return RoomDisplayTitle(code: head, note: tail)
            }
        }

        return RoomDisplayTitle(code: cleaned, note: nil)
    }

    private static func captureGroups(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges >= 3 else { return nil }
        var result: [String] = []
        for idx in 1..<match.numberOfRanges {
            guard let swiftRange = Range(match.range(at: idx), in: text) else { return nil }
            result.append(String(text[swiftRange]))
        }
        return result
    }

    static func dragPeriods(from base: Set<Int>, anchor: Int, end: Int) -> Set<Int> {
        guard (1...13).contains(anchor), (1...13).contains(end) else { return base }
        let range = min(anchor, end)...max(anchor, end)
        return base.contains(anchor) ? base.subtracting(range) : base.union(range)
    }

    static func roomColumns(width: CGFloat, accessibility: Bool) -> Int {
        if accessibility { return width >= 550 ? 2 : 1 }
        if width >= 301 { return 4 }
        if width >= 224 { return 3 }
        return width >= 147 ? 2 : 1
    }

    static func roomRowHeights(_ heights: [CGFloat], columns: Int) -> [CGFloat] {
        stride(from: 0, to: heights.count, by: columns).map { start in
            max(60, heights[start..<min(start + columns, heights.count)].max() ?? 0)
        }
    }

    static func groupSelectionState(
        selected: Set<Int>,
        group: ClassroomPeriodGroup
    ) -> ClassroomGroupSelectionState {
        let count = group.periods.filter { selected.contains($0) }.count
        if count == 0 { return .none }
        if count == group.periods.count { return .all }
        return .partial
    }

    static func toggleGroup(
        selected: Set<Int>,
        group: ClassroomPeriodGroup
    ) -> Set<Int> {
        if groupSelectionState(selected: selected, group: group) == .all {
            return selected.subtracting(group.periods)
        }
        return selected.union(group.periods)
    }

    static func formatPeriods(_ periods: Set<Int>) -> String {
        let sorted = periods.filter { (1...13).contains($0) }.sorted()
        guard let first = sorted.first else { return "" }
        var ranges: [ClosedRange<Int>] = []
        var start = first
        var previous = first
        for value in sorted.dropFirst() {
            if value == previous + 1 {
                previous = value
            } else {
                ranges.append(start...previous)
                start = value
                previous = value
            }
        }
        ranges.append(start...previous)
        return ranges.map { range in
            range.lowerBound == range.upperBound ? "\(range.lowerBound)" : "\(range.lowerBound)–\(range.upperBound)"
        }.joined(separator: "、")
    }

    static func filterZhuoyueWing(
        _ result: ClassroomAvailability,
        campus: CampusChoice,
        filter: ZhuoyueWingFilter
    ) -> ClassroomAvailability {
        guard campus == .guzhenkou, filter != .all else { return result }
        return ClassroomAvailability(
            buildings: result.buildings,
            rooms: result.rooms.filter(filter.matches),
            fetchedAt: result.fetchedAt,
            query: result.query
        )
    }

    static func displayGroups(
        for rooms: [AvailableClassroom],
        onlyAvailable: Bool
    ) -> [BuildingRoomGroup] {
        var order: [String] = []
        var buckets: [String: [AvailableClassroom]] = [:]
        for room in rooms {
            if buckets[room.building] == nil {
                order.append(room.building)
                buckets[room.building] = []
            }
            buckets[room.building]?.append(room)
        }
        return order.compactMap { building in
            let allRooms = buckets[building] ?? []
            let shown = onlyAvailable ? allRooms.filter(\.available) : allRooms
            guard !shown.isEmpty else { return nil }
            return BuildingRoomGroup(
                building: building,
                rooms: shown,
                freeCount: allRooms.filter(\.available).count,
                totalCount: allRooms.count
            )
        }
    }

    static func shanghaiClockTimestamp(_ date: Date) -> String {
        let parts = CampusClock.calendar.dateComponents([.month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%02d-%02d %02d:%02d:%02d",
            parts.month ?? 0,
            parts.day ?? 0,
            parts.hour ?? 0,
            parts.minute ?? 0,
            parts.second ?? 0
        )
    }

    static func datePillLabel(for day: String) -> String {
        let weekday = CampusClock.weekday(day)
        return weekday.isEmpty ? day : "\(day) \(weekday)"
    }
}
