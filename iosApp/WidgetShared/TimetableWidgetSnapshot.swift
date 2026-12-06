import Foundation
import SwiftUI

enum TimetableWidgetKind {
    static let today = "com.upcpocket.ios.widget.timetable.today"
    static let todayTomorrow = "com.upcpocket.ios.widget.timetable.todayTomorrow"
    static let week = "com.upcpocket.ios.widget.timetable.week"
    static let all = [today, todayTomorrow, week]
}

enum TimetableWidgetSource: String, Codable, Sendable {
    case campus
    case imported

    var label: String {
        switch self {
        case .campus: "校园课表"
        case .imported: "导入课表"
        }
    }
}

enum TimetableWidgetStatus: String, Codable, Sendable {
    case ready
    case needsSync
    case noAccount
    case cleanupRequired
    case outsideTerm
}

enum TimetableWidgetDayState: String, Codable, Sendable {
    case courses
    case empty
    case unsynced
    case outsideTerm
}

struct TimetableWidgetCourse: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let location: String?
    let teacher: String?
    let firstPeriod: Int
    let lastPeriod: Int
    let startsAt: String?
    let endsAt: String?
    let startMinute: Int?
    let endMinute: Int?
    let colorIndex: Int

    var minuteRange: Range<Int>? {
        guard let start = startMinute,
              let end = endMinute,
              start >= 0,
              start < end,
              end <= 24 * 60 else {
            return nil
        }
        return start..<end
    }

    var periodLabel: String {
        firstPeriod == lastPeriod ? "第\(firstPeriod)节" : "第\(firstPeriod)–\(lastPeriod)节"
    }

    var compactPeriodLabel: String {
        firstPeriod == lastPeriod ? "\(firstPeriod)节" : "\(firstPeriod)–\(lastPeriod)节"
    }

    var timeLabel: String? {
        guard minuteRange != nil, let startsAt, let endsAt, !startsAt.isEmpty, !endsAt.isEmpty else {
            return nil
        }
        return "\(startsAt)–\(endsAt)"
    }
}

struct TimetableWidgetDay: Codable, Equatable, Identifiable, Sendable {
    var id: String { day }
    let day: String
    let weekNumber: Int?
    let state: TimetableWidgetDayState
    let fetchedAtEpochMillis: Int64?
    let courses: [TimetableWidgetCourse]
}

struct TimetableWidgetPayload: VersionedWidgetPayload {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let source: TimetableWidgetSource
    let status: TimetableWidgetStatus
    let generatedAtEpochMillis: Int64
    let paletteRawValue: String
    let days: [TimetableWidgetDay]

    func contentEquals(_ other: TimetableWidgetPayload?) -> Bool {
        guard let other else { return false }
        return schemaVersion == other.schemaVersion
            && source == other.source
            && status == other.status
            && paletteRawValue == other.paletteRawValue
            && days == other.days
    }
}

enum WidgetCampusClock {
    static let timeZone = TimeZone(identifier: "Asia/Shanghai")!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    private static let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private static let singleWeekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let dayOfMonth = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
              self.day(date) == day else {
            return nil
        }
        return date
    }

    static func date(on day: String, minute: Int) -> Date? {
        guard (0...(24 * 60)).contains(minute), let base = date(day) else { return nil }
        return calendar.date(byAdding: .minute, value: minute, to: base)
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func addingDays(_ offset: Int, to day: String) -> String? {
        guard let base = date(day) else { return nil }
        return calendar.date(byAdding: .day, value: offset, to: base).map(self.day)
    }

    static func weekStart(containing day: String) -> String {
        guard let base = date(day) else { return day }
        let weekdayIndex = calendar.component(.weekday, from: base) - 1 // 0 = Sunday
        return calendar.date(byAdding: .day, value: -weekdayIndex, to: base).map(self.day) ?? day
    }

    static func weekdayShort(_ day: String) -> String {
        guard let date = date(day) else { return "" }
        let idx = max(0, min(6, calendar.component(.weekday, from: date) - 1))
        return weekdayNames[idx]
    }

    static func singleWeekday(_ day: String) -> String {
        guard let date = date(day) else { return "" }
        let idx = max(0, min(6, calendar.component(.weekday, from: date) - 1))
        return singleWeekdayNames[idx]
    }

    static func shortDate(_ day: String) -> String {
        guard let date = date(day) else { return day }
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }

    static func monthDayWeekday(_ day: String) -> String {
        guard let date = date(day) else { return day }
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日 \(weekdayShort(day))"
    }

    static func clockLabel(_ date: Date) -> String {
        let minute = minuteOfDay(date)
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    static func shortUpdatedLabel(from date: Date, relativeTo now: Date) -> String {
        let targetParts = calendar.dateComponents([.year, .month, .day], from: date)
        let currentParts = calendar.dateComponents([.year, .month, .day], from: now)
        let time = clockLabel(date)
        if targetParts.year == currentParts.year,
           targetParts.month == currentParts.month,
           targetParts.day == currentParts.day {
            return time
        }
        if targetParts.year == currentParts.year {
            return String(format: "%02d-%02d %@", targetParts.month ?? 0, targetParts.day ?? 0, time)
        }
        return String(format: "%04d-%02d-%02d %@", targetParts.year ?? 0, targetParts.month ?? 0, targetParts.day ?? 0, time)
    }

    static func monthDayClock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日 \(clockLabel(date))"
    }

    static func nextMidnight(after date: Date) -> Date {
        let today = day(date)
        if let tomorrow = addingDays(1, to: today),
           let midnight = self.date(on: tomorrow, minute: 0) {
            return midnight
        }
        return date.addingTimeInterval(3600)
    }
}

enum WidgetCoursePalette {
    private static let classicColors: [Color] = [.blue, .teal, .orange, .indigo, .pink, .green, .purple, .cyan]
    private static let oceanColors: [Color] = [.blue, .teal, .indigo, .cyan, .mint, .purple, .green, .blue]
    private static let warmColors: [Color] = [.orange, .pink, .red, .purple, .brown, .yellow, .indigo, .teal]

    static func color(for index: Int, paletteRawValue: String) -> Color {
        let palette: [Color] = switch paletteRawValue {
        case "ocean": oceanColors
        case "warm": warmColors
        default: classicColors
        }
        let safeIndex = ((index % palette.count) + palette.count) % palette.count
        return palette[safeIndex]
    }

    static func paletteIndex(for name: String) -> Int {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        var hash: UInt32 = 2_166_136_261
        for byte in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return Int(hash % 8)
    }
}

enum TimetableWidgetDeepLink {
    static func timetableURL(day: String? = nil) -> URL {
        if let day, !day.isEmpty {
            var components = URLComponents()
            components.scheme = "upcpocket"
            components.host = "timetable"
            components.queryItems = [URLQueryItem(name: "day", value: day)]
            if let url = components.url { return url }
        }
        return URL(string: "upcpocket://timetable")!
    }

    static let accountURL = URL(string: "upcpocket://account")!
}
