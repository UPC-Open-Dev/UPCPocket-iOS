import Foundation

struct AcademicCalendarData: Decodable {
    let academicYear: String
    let publishedAt: Date
    let officialUrl: URL
    let officialListUrl: URL
    let audience: String
    let terms: [AcademicCalendarTerm]
    let events: [AcademicCalendarEvent]
    let notes: [AcademicCalendarNote]
    let classSchedule: [AcademicCalendarPeriod]

    static let bundled: AcademicCalendarData? = {
        guard let url = Bundle.main.url(forResource: "AcademicCalendar2026_2027", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? parse(data)
    }()

    static func parse(_ data: Data) throws -> AcademicCalendarData {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            let day = try value.decode(String.self)
            guard let date = CampusClock.date(day) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid campus calendar date")
            }
            return date
        }
        return try decoder.decode(Self.self, from: data)
    }

    func term(on date: Date) -> AcademicCalendarTerm? {
        let day = CampusClock.calendar.startOfDay(for: date)
        return terms.first { $0.start <= day && day <= $0.end }
    }

    func events(on date: Date) -> [AcademicCalendarEvent] {
        let day = CampusClock.calendar.startOfDay(for: date)
        return events.filter { $0.start <= day && day <= $0.end }
    }

    func weekLabel(on date: Date) -> String? {
        guard let term = term(on: date), let week = term.week(on: date) else { return nil }
        if events(on: date).contains(where: { $0.category == "exam" }) { return "考\(week)" }
        switch term.id {
        case "winter": return "寒\(week)"
        case "summer_term": return "小\(week)"
        case "summer": return "暑\(week)"
        default: return "\(week)周"
        }
    }

    func milestones(group: String = "all") -> [AcademicCalendarEvent] {
        events.filter { $0.milestone && (group == "all" || $0.termId == group) }
            .sorted { $0.start < $1.start }
    }

    /// Each row starts on Sunday. Trail and lead dates are retained for week labels.
    static func weeks(in month: Date) -> [[Date]] {
        let calendar = CampusClock.calendar
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let leading = calendar.component(.weekday, from: interval.start) - 1
        return (0..<((leading + count + 6) / 7)).map { row in
            (0..<7).compactMap { column in
                calendar.date(byAdding: .day, value: row * 7 + column - leading, to: interval.start)
            }
        }
    }
}

struct AcademicCalendarTerm: Decodable, Identifiable {
    let id: String
    let title: String
    let shortTitle: String
    let start: Date
    let end: Date
    let weeks: Int
    let kind: String

    var isTeaching: Bool { kind == "semester" || kind == "short_term" }

    func week(on date: Date) -> Int? {
        let calendar = CampusClock.calendar
        let day = calendar.startOfDay(for: date)
        guard start <= day, day <= end,
              let elapsed = calendar.dateComponents([.day], from: start, to: day).day else { return nil }
        let week = elapsed / 7 + 1
        return (1...max(1, weeks)).contains(week) ? week : nil
    }
}

struct AcademicCalendarEvent: Decodable {
    let title: String
    let start: Date
    let end: Date
    let audience: String
    let shortLabel: String
    let category: String
    let suspendClasses: Bool
    let termId: String
    let milestone: Bool
}

struct AcademicCalendarNote: Decodable {
    let termId: String
    let text: String
}

struct AcademicCalendarPeriod: Decodable, Identifiable {
    let period: Int
    let start: String
    let end: String
    let session: String

    var id: Int { period }
}
