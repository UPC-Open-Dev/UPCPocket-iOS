import Foundation

struct CustomTimetableCourse: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    let termYear: String
    let term: String
    let courseName: String
    let weekday: Int
    let startPeriod: Int
    let endPeriod: Int
    let weeks: [Int]
    let teacher: String?
    let location: String?
    let note: String?
    let ignoredConflictSignatures: Set<String>
    let createdAtEpochMillis: Int64
    let updatedAtEpochMillis: Int64

    init(
        id: String,
        termYear: String,
        term: String,
        courseName: String,
        weekday: Int,
        startPeriod: Int,
        endPeriod: Int,
        weeks: [Int],
        teacher: String? = nil,
        location: String? = nil,
        note: String? = nil,
        ignoredConflictSignatures: Set<String> = [],
        createdAtEpochMillis: Int64,
        updatedAtEpochMillis: Int64
    ) {
        self.id = id
        self.termYear = termYear
        self.term = term
        self.courseName = courseName
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.weeks = weeks
        self.teacher = teacher
        self.location = location
        self.note = note
        self.ignoredConflictSignatures = ignoredConflictSignatures
        self.createdAtEpochMillis = createdAtEpochMillis
        self.updatedAtEpochMillis = updatedAtEpochMillis
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        termYear = try container.decode(String.self, forKey: .termYear)
        term = try container.decode(String.self, forKey: .term)
        courseName = try container.decode(String.self, forKey: .courseName)
        weekday = try container.decode(Int.self, forKey: .weekday)
        startPeriod = try container.decode(Int.self, forKey: .startPeriod)
        endPeriod = try container.decode(Int.self, forKey: .endPeriod)
        weeks = try container.decode([Int].self, forKey: .weeks)
        teacher = try container.decodeIfPresent(String.self, forKey: .teacher)
        location = try container.decodeIfPresent(String.self, forKey: .location)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        ignoredConflictSignatures = try container.decodeIfPresent(Set<String>.self, forKey: .ignoredConflictSignatures) ?? []
        createdAtEpochMillis = try container.decode(Int64.self, forKey: .createdAtEpochMillis)
        updatedAtEpochMillis = try container.decode(Int64.self, forKey: .updatedAtEpochMillis)
    }

    var termID: TermID { TermID(year: termYear, term: term) }

    var isValid: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !termYear.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !courseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (1...7).contains(weekday) &&
        (1...14).contains(startPeriod) &&
        (startPeriod...14).contains(endPeriod) &&
        !weeks.isEmpty &&
        weeks.allSatisfy { (1...30).contains($0) } &&
        weeks == Array(Set(weeks)).sorted()
    }

    func toMeeting(on day: String) -> CourseMeeting {
        let weekText = formatCustomWeeksLabel(weeks)
        return CourseMeeting(
            id: "custom:\(id):\(day):\(startPeriod)-\(endPeriod)",
            name: courseName,
            day: day,
            firstPeriod: startPeriod,
            lastPeriod: endPeriod,
            location: location,
            teacher: teacher,
            weeks: weekText.isEmpty ? "" : "第 \(weekText) 周",
            customCourseID: id,
            customNote: note
        )
    }
}

struct CustomTimetableCourseDraft: Equatable, Sendable {
    let termYear: String
    let term: String
    let courseName: String
    let weekday: Int
    let startPeriod: Int
    let endPeriod: Int
    let weeks: [Int]
    let teacher: String?
    let location: String?
    let note: String?

    init(
        termYear: String,
        term: String,
        courseName: String,
        weekday: Int,
        startPeriod: Int,
        endPeriod: Int,
        weeks: [Int],
        teacher: String? = nil,
        location: String? = nil,
        note: String? = nil
    ) {
        self.termYear = termYear
        self.term = term
        self.courseName = courseName
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.weeks = weeks
        self.teacher = teacher
        self.location = location
        self.note = note
    }

    func normalized() -> CustomTimetableCourseDraft? {
        let cleanName = String(courseName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let cleanYear = termYear.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanWeeks = Array(Set(weeks.filter { (1...30).contains($0) })).sorted()
        guard !cleanName.isEmpty,
              !cleanYear.isEmpty,
              !cleanTerm.isEmpty,
              !cleanWeeks.isEmpty,
              (1...7).contains(weekday),
              (1...14).contains(startPeriod),
              (startPeriod...14).contains(endPeriod) else {
            return nil
        }

        func cleanOptional(_ raw: String?, limit: Int) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return String(trimmed.prefix(limit))
        }

        return CustomTimetableCourseDraft(
            termYear: cleanYear,
            term: cleanTerm,
            courseName: cleanName,
            weekday: weekday,
            startPeriod: startPeriod,
            endPeriod: endPeriod,
            weeks: cleanWeeks,
            teacher: cleanOptional(teacher, limit: 40),
            location: cleanOptional(location, limit: 60),
            note: cleanOptional(note, limit: 120)
        )
    }
}

enum TimetableConflictKind: String, Codable, Equatable, Sendable {
    case duplicate = "DUPLICATE"
    case timeOverlap = "TIME_OVERLAP"
}

struct TimetableCourseConflict: Identifiable, Equatable, Sendable {
    var id: String { "\(customCourseId)|\(signature)" }
    let customCourseId: String
    let customCourseName: String
    let officialCourseName: String
    let day: String
    let week: Int
    let weekday: Int
    let startPeriod: Int
    let endPeriod: Int
    let officialStartPeriod: Int
    let officialEndPeriod: Int
    let kind: TimetableConflictKind
    let signature: String
}

enum BuiltInTimetableTerms {
    static let defaultTerms: [SchoolTerm] = [
        SchoolTerm(
            id: TermID(year: "2026-2027", term: "1"),
            label: "2026-2027 第一学期",
            startDate: "2026-09-06",
            totalWeeks: 19
        ),
        SchoolTerm(
            id: TermID(year: "2026-2027", term: "2"),
            label: "2026-2027 第二学期",
            startDate: "2027-02-21",
            totalWeeks: 18
        ),
        SchoolTerm(
            id: TermID(year: "2026-2027", term: "3"),
            label: "2026-2027 夏季小学期",
            startDate: "2027-06-27",
            totalWeeks: 3
        )
    ]

    static func mergeTerms(official: [SchoolTerm], builtIn: [SchoolTerm] = defaultTerms) -> [SchoolTerm] {
        func deduplicated(_ terms: [SchoolTerm]) -> [SchoolTerm] {
            var seen = Set<TermID>()
            return terms.filter { seen.insert($0.id).inserted }
        }
        let cleanOfficial = deduplicated(official)
        let cleanBuiltIn = deduplicated(builtIn)
        if cleanOfficial.isEmpty { return cleanBuiltIn }
        if cleanBuiltIn.isEmpty { return cleanOfficial }
        let officialKeys = Set(cleanOfficial.map(\.id))
        return cleanOfficial + cleanBuiltIn.filter { !officialKeys.contains($0.id) }
    }

    static func mergedIndex(from base: SchoolIndex?, builtIn: [SchoolTerm] = defaultTerms) -> SchoolIndex {
        SchoolIndex(
            terms: mergeTerms(official: base?.terms ?? [], builtIn: builtIn),
            currentTerm: base?.currentTerm,
            reportedWeek: base?.reportedWeek
        )
    }

    static func weekDates(term: SchoolTerm, week: Int) -> [String] {
        let safeTotal = max(1, term.totalWeeks)
        let safeWeek = min(max(week, 1), safeTotal)
        let startOffset = (safeWeek - 1) * 7
        return (0..<7).compactMap { CampusClock.addingDays(startOffset + $0, to: term.startDate) }
    }

    static func resolveTermWeek(on day: String, in terms: [SchoolTerm]) -> (term: SchoolTerm, week: Int)? {
        for term in terms {
            if let week = term.week(on: day) {
                return (term, week)
            }
        }
        return nil
    }
}

/**
 * Returns the term containing `today`, or the next upcoming term during vacation,
 * falling back to the last term if all terms have ended.
 */
func resolveRealCurrentTerm(today: String, terms: [SchoolTerm]) -> SchoolTerm? {
    guard !terms.isEmpty else { return nil }
    if let match = BuiltInTimetableTerms.resolveTermWeek(on: today, in: terms) {
        return match.term
    }
    let sorted = terms.sorted { $0.startDate < $1.startDate }
    return sorted.first { $0.startDate >= today } ?? sorted.last
}

func formatCustomWeeksLabel(_ weeks: [Int]) -> String {
    let sorted = Array(Set(weeks.filter { (1...30).contains($0) })).sorted()
    guard let first = sorted.first else { return "" }
    if sorted.count == 1 { return String(first) }
    let allOdd = sorted.allSatisfy { $0 % 2 == 1 }
    let allEven = sorted.allSatisfy { $0 % 2 == 0 }
    if allOdd || allEven {
        let stepTwo = zip(sorted, sorted.dropFirst()).allSatisfy { $1 - $0 == 2 }
        if stepTwo, let last = sorted.last {
            return "\(first)-\(last)(\(allOdd ? "单" : "双"))"
        }
    }
    var ranges: [String] = []
    var start = first
    var prev = first
    for value in sorted.dropFirst() {
        if value == prev + 1 {
            prev = value
        } else {
            ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
            start = value
            prev = value
        }
    }
    ranges.append(start == prev ? "\(start)" : "\(start)-\(prev)")
    return ranges.joined(separator: ", ")
}

func projectCustomCoursesForWeek(
    _ customCourses: [CustomTimetableCourse],
    term: SchoolTerm,
    week: Int,
    days: [String]
) -> [CourseMeeting] {
    guard !customCourses.isEmpty, !days.isEmpty else { return [] }
    let dayByISOWeekday: [Int: String] = days.reduce(into: [:]) { result, day in
        if let iso = CampusClock.isoWeekday(for: day), result[iso] == nil {
            result[iso] = day
        }
    }
    return customCourses.compactMap { course in
        guard course.termID == term.id,
              course.weeks.contains(week),
              let day = dayByISOWeekday[course.weekday] else {
            return nil
        }
        return course.toMeeting(on: day)
    }
}

func projectCustomCoursesForDate(
    _ customCourses: [CustomTimetableCourse],
    day: String,
    terms: [SchoolTerm]
) -> [CourseMeeting] {
    guard !customCourses.isEmpty,
          let isoWeekday = CampusClock.isoWeekday(for: day),
          let match = BuiltInTimetableTerms.resolveTermWeek(on: day, in: terms) else {
        return []
    }
    return customCourses.compactMap { course in
        guard course.termID == match.term.id,
              course.weeks.contains(match.week),
              course.weekday == isoWeekday else {
            return nil
        }
        return course.toMeeting(on: day)
    }
}

func mergeSchoolWeek(
    base: SchoolWeek?,
    term: SchoolTerm,
    selection: WeekSelection,
    customCourses: [CustomTimetableCourse],
    onlyCustom: Bool
) -> SchoolWeek? {
    let days = base?.days ?? BuiltInTimetableTerms.weekDates(term: term, week: selection.number)
    let custom = projectCustomCoursesForWeek(customCourses, term: term, week: selection.number, days: days)
    if onlyCustom {
        return SchoolWeek(
            selection: selection,
            days: days,
            courses: custom,
            fetchedAt: base?.fetchedAt ?? .now,
            isImported: base?.isImported ?? false
        )
    }
    if let base {
        guard !custom.isEmpty else { return base }
        return SchoolWeek(
            selection: base.selection,
            days: base.days,
            courses: base.courses + custom,
            fetchedAt: base.fetchedAt,
            isImported: base.isImported
        )
    }
    guard !custom.isEmpty else { return nil }
    return SchoolWeek(
        selection: selection,
        days: days,
        courses: custom,
        fetchedAt: .now,
        isImported: false
    )
}

private let conflictStripRegex = try! NSRegularExpression(pattern: #"[\s()（）【】\[\]\-—_·:：,，.。/、]+"#)

func normalizeCourseNameForConflict(_ raw: String) -> String {
    let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let range = NSRange(lowered.startIndex..<lowered.endIndex, in: lowered)
    return conflictStripRegex.stringByReplacingMatches(in: lowered, options: [], range: range, withTemplate: "")
}

func detectCustomCourseConflicts(
    officialMeetings: [CourseMeeting],
    customCourses: [CustomTimetableCourse],
    term: SchoolTerm,
    week: Int,
    days: [String]
) -> [TimetableCourseConflict] {
    guard !officialMeetings.isEmpty, !customCourses.isEmpty, !days.isEmpty else { return [] }
    let realOfficials = officialMeetings.filter { !$0.isCustom }
    guard !realOfficials.isEmpty else { return [] }

    let byID = Dictionary(customCourses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let customMeetings = projectCustomCoursesForWeek(customCourses, term: term, week: week, days: days)
    var seen = Set<String>()
    var conflicts: [TimetableCourseConflict] = []

    for customMeeting in customMeetings {
        guard let courseID = customMeeting.customCourseID,
              let course = byID[courseID] else {
            continue
        }
        let normCustom = normalizeCourseNameForConflict(customMeeting.name)
        for official in realOfficials {
            guard official.day == customMeeting.day else { continue }
            let overlaps = customMeeting.firstPeriod <= official.lastPeriod &&
                official.firstPeriod <= customMeeting.lastPeriod
            guard overlaps else { continue }
            let normOfficial = normalizeCourseNameForConflict(official.name)
            let isDuplicate = !normCustom.isEmpty && !normOfficial.isEmpty && (
                normCustom == normOfficial ||
                (normCustom.count >= 2 && normOfficial.count >= 2 &&
                    (normCustom.contains(normOfficial) || normOfficial.contains(normCustom)))
            )
            let kind: TimetableConflictKind = isDuplicate ? .duplicate : .timeOverlap
            let signature = "\(kind.rawValue)|\(week)|\(course.weekday)|\(customMeeting.firstPeriod)-\(customMeeting.lastPeriod)|\(normOfficial)"
            guard !course.ignoredConflictSignatures.contains(signature) else { continue }
            let dedupKey = "\(course.id)|\(signature)"
            guard seen.insert(dedupKey).inserted else { continue }
            conflicts.append(
                TimetableCourseConflict(
                    customCourseId: course.id,
                    customCourseName: course.courseName,
                    officialCourseName: official.name,
                    day: customMeeting.day,
                    week: week,
                    weekday: course.weekday,
                    startPeriod: customMeeting.firstPeriod,
                    endPeriod: customMeeting.lastPeriod,
                    officialStartPeriod: official.firstPeriod,
                    officialEndPeriod: official.lastPeriod,
                    kind: kind,
                    signature: signature
                )
            )
        }
    }

    return conflicts.sorted { lhs, rhs in
        let lRank = lhs.kind == .duplicate ? 0 : 1
        let rRank = rhs.kind == .duplicate ? 0 : 1
        return (lRank, lhs.day, lhs.startPeriod, lhs.customCourseName) <
            (rRank, rhs.day, rhs.startPeriod, rhs.customCourseName)
    }
}
