import Foundation
import UPCPocketKit

enum CampusChoice: String, CaseIterable, Identifiable {
    case tangdaowan
    case guzhenkou

    var id: Self { self }

    var name: String {
        switch self {
        case .tangdaowan: "唐岛湾"
        case .guzhenkou: "古镇口"
        }
    }

    var schoolLabel: String {
        switch self {
        case .tangdaowan: "唐岛湾校区"
        case .guzhenkou: "古镇口校区"
        }
    }
}

enum CampusClock {
    static let timeZone = TimeZone(identifier: "Asia/Shanghai")!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    private struct DayFields: Sendable {
        let date: Date
        let weekday: String
        let longDate: String

        init(date: Date, parts: DateComponents, weekday: String) {
            self.date = date
            self.weekday = weekday
            longDate = "\(parts.month ?? 0)月\(parts.day ?? 0)日 星期\(weekday.dropFirst())"
        }
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var fieldsByDay: [String: DayFields] = [:]
    private nonisolated(unsafe) static var dayByBucket: [Int: String] = [:]
    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    // Asia/Shanghai has stayed fixed at UTC+8 without DST since 1992.
    private static let fixedUtcPlus8Epoch: TimeInterval = 694_224_000

    static func day(_ date: Date) -> String {
        let timestamp = date.timeIntervalSince1970
        let bucket: Int? = timestamp >= fixedUtcPlus8Epoch && timestamp < 4_102_444_800
            ? Int(floor((timestamp + 28_800) / 86_400))
            : nil
        if let bucket, let cached = cacheLock.withLock({ dayByBucket[bucket] }) {
            return cached
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 0
        let month = parts.month ?? 0
        let day = parts.day ?? 0
        let formatted: String
        if (0...9999).contains(year), (0...99).contains(month), (0...99).contains(day) {
            formatted = String(unsafeUninitializedCapacity: 10) { buffer in
                buffer[0] = UInt8(48 + year / 1000)
                buffer[1] = UInt8(48 + (year / 100) % 10)
                buffer[2] = UInt8(48 + (year / 10) % 10)
                buffer[3] = UInt8(48 + year % 10)
                buffer[4] = 45
                buffer[5] = UInt8(48 + month / 10)
                buffer[6] = UInt8(48 + month % 10)
                buffer[7] = 45
                buffer[8] = UInt8(48 + day / 10)
                buffer[9] = UInt8(48 + day % 10)
                return 10
            }
        } else {
            formatted = String(format: "%04d-%02d-%02d", year, month, day)
        }
        if let bucket {
            cacheLock.withLock {
                if dayByBucket[bucket] == nil, dayByBucket.count >= 512 {
                    dayByBucket.removeAll(keepingCapacity: true)
                }
                dayByBucket[bucket] = formatted
            }
        }
        return formatted
    }

    static func date(_ day: String) -> Date? { fields(for: day)?.date }

    private static func fields(for day: String) -> DayFields? {
        if let cached = cacheLock.withLock({ fieldsByDay[day] }) { return cached }
        var year = 0
        var month = 0
        var dayOfMonth = 0
        var parsedFast = false
        if day.utf8.count == 10 {
            let utf8 = day.utf8
            let i0 = utf8.startIndex
            let i1 = utf8.index(after: i0)
            let i2 = utf8.index(after: i1)
            let i3 = utf8.index(after: i2)
            let i4 = utf8.index(after: i3)
            let i5 = utf8.index(after: i4)
            let i6 = utf8.index(after: i5)
            let i7 = utf8.index(after: i6)
            let i8 = utf8.index(after: i7)
            let i9 = utf8.index(after: i8)
            let d0 = utf8[i0], d1 = utf8[i1], d2 = utf8[i2], d3 = utf8[i3], s1 = utf8[i4]
            let m0 = utf8[i5], m1 = utf8[i6], s2 = utf8[i7], n0 = utf8[i8], n1 = utf8[i9]
            if s1 == 45, s2 == 45,
               (48...57).contains(d0), (48...57).contains(d1), (48...57).contains(d2), (48...57).contains(d3),
               (48...57).contains(m0), (48...57).contains(m1), (48...57).contains(n0), (48...57).contains(n1) {
                year = Int(d0 - 48) * 1000 + Int(d1 - 48) * 100 + Int(d2 - 48) * 10 + Int(d3 - 48)
                month = Int(m0 - 48) * 10 + Int(m1 - 48)
                dayOfMonth = Int(n0 - 48) * 10 + Int(n1 - 48)
                parsedFast = true
            }
        }
        if !parsedFast {
            let parts = day.split(separator: "-")
            guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
            (year, month, dayOfMonth) = (y, m, d)
        }
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
              Self.day(date) == day else { return nil }
        let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
        let info = DayFields(date: date, parts: parts, weekday: weekdays[(parts.weekday ?? 1) - 1])
        cacheLock.withLock {
            if fieldsByDay[day] == nil, fieldsByDay.count >= 512 {
                fieldsByDay.removeAll(keepingCapacity: true)
            }
            fieldsByDay[day] = info
        }
        return info
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func weekday(_ day: String) -> String {
        fields(for: day)?.weekday ?? ""
    }

    static func isoWeekday(for day: String) -> Int? {
        guard let date = date(day) else { return nil }
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }

    static func isoWeekdayLabel(_ iso: Int) -> String {
        switch iso {
        case 1: "周一"
        case 2: "周二"
        case 3: "周三"
        case 4: "周四"
        case 5: "周五"
        case 6: "周六"
        case 7: "周日"
        default: "未知"
        }
    }

    static func shortDate(_ day: String) -> String {
        String(day.dropFirst(5)).replacingOccurrences(of: "-", with: "/")
    }

    static func compactDate(_ day: String) -> String {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let dayOfMonth = Int(parts[2]) else {
            return shortDate(day)
        }
        return "\(month)/\(dayOfMonth)"
    }

    static func longDate(_ day: String) -> String {
        fields(for: day)?.longDate ?? day
    }

    static func addingDays(_ offset: Int, to day: String) -> String? {
        guard let date = date(day) else { return nil }
        return calendar.date(byAdding: .day, value: offset, to: date).map(CampusClock.day)
    }

    static func clockLabel(_ date: Date) -> String {
        let minute = minuteOfDay(date)
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

enum WeekLayout {
    static let periods = 1...12

    static func usesColumns(width: CGFloat, accessibilitySize: Bool) -> Bool {
        width >= 280 && !accessibilitySize
    }
}

struct TermID: Hashable, Sendable {
    let year: String
    let term: String
}

struct SchoolTerm: Identifiable, Sendable {
    let id: TermID
    let label: String
    let startDate: String
    let totalWeeks: Int

    func week(on day: String) -> Int? {
        guard let start = CampusClock.date(startDate), let date = CampusClock.date(day),
              let elapsed = CampusClock.calendar.dateComponents([.day], from: start, to: date).day,
              elapsed >= 0 else { return nil }
        let week = elapsed / 7 + 1
        return week <= totalWeeks ? week : nil
    }
}

struct WeekSelection: Hashable, Sendable {
    let term: TermID
    let number: Int
}

struct SchoolIndex: Sendable {
    let terms: [SchoolTerm]
    let currentTerm: TermID?
    let reportedWeek: Int?

    func term(_ id: TermID) -> SchoolTerm? {
        terms.first { $0.id == id }
    }

    func contains(_ selection: WeekSelection) -> Bool {
        guard let term = term(selection.term) else { return false }
        return (1...term.totalWeeks).contains(selection.number)
    }

    func activeWeek(on day: String) -> WeekSelection? {
        if let current = currentTerm.flatMap(term), let week = current.week(on: day) {
            return WeekSelection(term: current.id, number: week)
        }
        for term in terms.sorted(by: { $0.startDate > $1.startDate }) {
            if let week = term.week(on: day) {
                return WeekSelection(term: term.id, number: week)
            }
        }
        return nil
    }

    func suggestedWeek(on day: String) -> WeekSelection? {
        if let active = activeWeek(on: day) { return active }
        if let current = currentTerm.flatMap(term) {
            return WeekSelection(term: current.id, number: reportedWeek ?? 1)
        }
        return terms.max(by: { $0.startDate < $1.startDate }).map { WeekSelection(term: $0.id, number: 1) }
    }
}

struct CourseMeeting: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let day: String
    let firstPeriod: Int
    let lastPeriod: Int
    let location: String?
    let teacher: String?
    let weeks: String
    var importedTime: BellTime? = nil
    var customCourseID: String? = nil
    var customNote: String? = nil

    var isCustom: Bool { customCourseID != nil }

    func visiblePeriods(isImported: Bool) -> ClosedRange<Int>? {
        guard firstPeriod <= lastPeriod else { return nil }
        if !isImported && !isCustom && (!WeekLayout.periods.contains(firstPeriod) || !WeekLayout.periods.contains(lastPeriod)) {
            return nil
        }
        let first = max(firstPeriod, WeekLayout.periods.lowerBound)
        let last = min(lastPeriod, WeekLayout.periods.upperBound)
        return first <= last ? first...last : nil
    }

    var periods: String {
        firstPeriod == lastPeriod ? "第 \(firstPeriod) 节" : "第 \(firstPeriod)–\(lastPeriod) 节"
    }
}

struct SchoolWeek: Sendable {
    let selection: WeekSelection
    let days: [String]
    let courses: [CourseMeeting]
    let fetchedAt: Date
    let isImported: Bool
    let presentationID = UUID()

    private let presentation = Presentation()

    init(selection: WeekSelection, days: [String], courses: [CourseMeeting], fetchedAt: Date, isImported: Bool = false) {
        self.selection = selection
        self.days = days
        self.courses = courses
        self.fetchedAt = fetchedAt
        self.isImported = isImported
    }

    init(_ week: TimetableWeek, isImported: Bool = false) {
        self.init(
            selection: WeekSelection(term: TermID(year: week.term.year, term: week.term.term), number: Int(week.week)),
            days: week.dates,
            courses: week.meetings.map { CourseMeeting(
                id: $0.id, name: $0.name, day: $0.date, firstPeriod: Int($0.startPeriod), lastPeriod: Int($0.endPeriod),
                location: $0.location, teacher: $0.teacher, weeks: $0.weekLabel,
                importedTime: $0.importedClock.flatMap { clock in
                    let parts = clock.split(separator: "–")
                    return parts.count == 2 ? BellTime(startsAt: String(parts[0]), endsAt: String(parts[1])) : nil
                }
            ) },
            fetchedAt: Date(timeIntervalSince1970: Double(week.fetchedAtEpochMillis) / 1000),
            isImported: isImported
        )
    }

    var hasCourses: Bool {
        presentation.lock.withLock { !indexedCourses().isEmpty }
    }

    func courses(on day: String) -> [CourseMeeting] {
        presentation.lock.withLock { indexedCourses()[day] ?? [] }
    }

    var gridBlocks: [String: [TimetableGridBlock]] {
        presentation.lock.withLock {
            if let cached = presentation.blocks { return cached }
            let blocks = indexedCourses().mapValues { TimetableGridBlock.merge(sortedCourses: $0, isImported: isImported) }
            presentation.blocks = blocks
            return blocks
        }
    }

    // The presentation lock protects both indexes. Weeks built during import are indexed on first use.
    private func indexedCourses() -> [String: [CourseMeeting]] {
        if let cached = presentation.courses { return cached }
        let visible = courses.filter { $0.visiblePeriods(isImported: isImported) != nil }
        let grouped = Dictionary(grouping: visible, by: \.day).mapValues { meetings in
            meetings.sorted { ($0.firstPeriod, $0.lastPeriod, $0.id) < ($1.firstPeriod, $1.lastPeriod, $1.id) }
        }
        presentation.courses = grouped
        return grouped
    }

    private final class Presentation: @unchecked Sendable {
        let lock = NSLock()
        var courses: [String: [CourseMeeting]]?
        var blocks: [String: [TimetableGridBlock]]?
    }

    func nextCourse(at now: Date, time: (CourseMeeting) -> BellTime?) -> CourseMeeting? {
        let minute = CampusClock.minuteOfDay(now)
        return courses(on: CampusClock.day(now)).first {
            guard let starts = time($0)?.startMinute else { return false }
            return starts >= minute
        }
    }
}

struct BellTime: Equatable, Sendable {
    let startsAt: String
    let endsAt: String

    var startMinute: Int? { minute(startsAt) }
    var endMinute: Int? { endsAt == "24:00" ? 1440 : minute(endsAt) }

    private func minute(_ time: String) -> Int? {
        let components = time.split(separator: ":")
        guard components.count == 2,
              let hour = Int(components[0]), (0..<24).contains(hour),
              let minute = Int(components[1]), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    var label: String { "\(startsAt)–\(endsAt)" }
}

struct ClassroomFilters: Equatable {
    static let allBuildings = "全部"

    var campus: CampusChoice
    var day: String
    var building = ClassroomFilters.allBuildings
    var periods: Set<Int> = [1, 2, 3, 4, 5]
}

struct AvailableClassroom: Identifiable, Equatable {
    let id: String
    let name: String
    let building: String
    let capacity: Int?
    var available: Bool = true
    var campus: String = ""
}

struct ClassroomAvailability: Equatable {
    let buildings: [String]
    let rooms: [AvailableClassroom]
    var fetchedAt: Date = .now
    var query: ClassroomFilters? = nil

    var availableRooms: [AvailableClassroom] { rooms.filter(\.available) }
}

enum LoadPhase<Value> {
    case idle
    case loading
    case ready(Value)
    case failed(PocketIssue)

    init(_ result: Result<Value, PocketIssue>) {
        switch result {
        case .success(let value): self = .ready(value)
        case .failure(let issue): self = .failed(issue)
        }
    }

    var value: Value? {
        if case .ready(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

enum PocketIssue: String, LocalizedError {
    case invalidInput = "INVALID_INPUT"
    case authRequired = "AUTH_REQUIRED"
    case loginInProgress = "LOGIN_IN_PROGRESS"
    case superseded = "SUPERSEDED"
    case cacheMissing = "CACHE_MISSING"
    case network = "NETWORK"
    case timeout = "TIMEOUT"
    case upstream = "UPSTREAM"
    case invalidResponse = "PROTOCOL"
    case responseTooLarge = "RESPONSE_TOO_LARGE"
    case storage = "STORAGE"
    case closedSource = "CLOSED_SOURCE"
    case blockedPage
    case webConnection
    case unexpected

    init(sharedCode: String?) {
        self = sharedCode.flatMap(Self.init(rawValue:)) ?? .unexpected
    }

    var errorDescription: String? { detail }

    var title: String {
        switch self {
        case .closedSource: "公开版暂不提供"
        case .invalidInput: "请检查查询条件"
        case .authRequired: "需要校园登录"
        case .loginInProgress: "正在处理校园登录"
        case .superseded: "请求已被替换"
        case .cacheMissing: "还没有缓存"
        case .network: "无法连接校园服务"
        case .timeout: "校园服务响应超时"
        case .upstream: "校园服务暂时不可用"
        case .invalidResponse, .responseTooLarge: "无法读取校园服务返回的数据"
        case .storage: "无法访问本机课表缓存"
        case .blockedPage: "已阻止这次页面跳转"
        case .webConnection: "无法加载校方登录页面"
        case .unexpected: "操作未完成"
        }
    }

    var detail: String {
        switch self {
        case .closedSource: "该校内接口实现已按安全要求闭源，公开仓库仅保留接口骨架与本地离线功能。"
        case .invalidInput: "核对日期、周次或节次后重试。"
        case .authRequired: "完成校方统一认证后，即可同步课表。"
        case .loginInProgress: "请先完成或关闭校园登录，再重试。"
        case .superseded: "确认当前周次和登录状态，再重新操作。"
        case .cacheMissing: "同步所需教学周后，就能离线查看。"
        case .network, .webConnection: "检查网络是否能访问学校服务，然后重试。"
        case .timeout, .upstream: "请稍后重试。"
        case .invalidResponse, .responseTooLarge: "请稍后重试，或通过校方入口查看。"
        case .storage: "检查设备可用空间后重试。"
        case .blockedPage: "请重新加载校方统一认证页面。"
        case .unexpected: "请重试当前操作。"
        }
    }
}
