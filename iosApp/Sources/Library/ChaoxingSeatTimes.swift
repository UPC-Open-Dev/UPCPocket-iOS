import Foundation

enum ChaoxingSeatTimes {
    static let unknownSubmissionMessage = "提交结果未知；请到学校记录核对，勿重复提交。"
    static let zone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!

    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = zone
        return cal
    }

    static func dateOptions(now: Date = .now) -> [String] {
        let cal = calendar
        let startOfToday = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday
        return [formatDate(startOfToday), formatDate(tomorrow)]
    }

    static func shortDate(_ value: String) -> String {
        String(value.suffix(5))
    }

    static func formatDate(_ date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    static func parseDate(_ raw: String) -> Date? {
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else { return nil }
        var comps = DateComponents()
        comps.timeZone = zone
        comps.year = year
        comps.month = month
        comps.day = day
        guard let candidate = calendar.date(from: comps) else { return nil }
        return formatDate(candidate) == raw ? candidate : nil
    }

    static func validTimeRules(_ detail: ChaoxingSeatRoomDetail) -> Bool {
        !detail.closed &&
            detail.timeUnit > 0 &&
            (0...1439).contains(detail.startMinute) &&
            (1...1440).contains(detail.endMinute) &&
            detail.startMinute < detail.endMinute
    }

    private static func allowedStart(
        detail: ChaoxingSeatRoomDetail,
        start: Int,
        date: String?,
        now: Date
    ) -> Bool {
        guard validTimeRules(detail),
              start >= detail.startMinute,
              start < detail.endMinute,
              (start - detail.startMinute) % detail.timeUnit == 0 else { return false }
        guard let date else { return true }
        guard let dayStart = parseDate(date) else { return false }
        let slotDate = dayStart.addingTimeInterval(TimeInterval(start * 60))
        return slotDate >= now
    }

    static func endOptions(
        detail: ChaoxingSeatRoomDetail,
        start: Int,
        date: String? = nil,
        now: Date = .now
    ) -> [Int] {
        guard allowedStart(detail: detail, start: start, date: date, now: now) else { return [] }
        var result: [Int] = []
        var end = start + detail.timeUnit
        while end <= detail.endMinute {
            let duration = end - start
            let minOk = detail.minDurationMinutes.map { duration >= $0 } ?? true
            let maxOk = detail.maxDurationMinutes.map { duration <= $0 } ?? true
            if minOk && maxOk { result.append(end) }
            end += detail.timeUnit
        }
        return result
    }

    static func startOptions(
        detail: ChaoxingSeatRoomDetail,
        date: String? = nil,
        now: Date = .now
    ) -> [Int] {
        guard validTimeRules(detail) else { return [] }
        var result: [Int] = []
        var start = detail.startMinute
        while start < detail.endMinute {
            if !endOptions(detail: detail, start: start, date: date, now: now).isEmpty {
                result.append(start)
            }
            start += detail.timeUnit
        }
        return result
    }

    static func timeUnavailableReason(
        detail: ChaoxingSeatRoomDetail,
        date: String,
        now: Date = .now
    ) -> String? {
        if detail.closed { return "当前房间未开放" }
        guard validTimeRules(detail) else { return "时间规则不可用" }
        guard let parsedDay = parseDate(date) else { return "日期不可用" }
        let today = calendar.startOfDay(for: now)
        if parsedDay < today { return "日期已过期" }
        if !startOptions(detail: detail, date: date, now: now).isEmpty { return nil }
        return parsedDay == today ? "今天已无符合时长规则的时段" : "没有符合时长规则的时段"
    }

    static func availability(
        room: ChaoxingSeatRoom,
        selectedDate: String,
        now: Date = .now
    ) -> String? {
        let today = formatDate(now)
        guard selectedDate == today else { return nil }
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if minute < room.startMinute { return "未到开放时间" }
        if minute >= room.endMinute { return "今日已结束" }
        return nil
    }

    static func formatMinute(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    static func formatDuration(_ minutes: Int) -> String {
        if minutes <= 0 { return "时长未知" }
        if minutes < 60 { return "\(minutes) 分钟" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }
}
