import Foundation

enum ShiguangItemKind: String, Equatable, Sendable {
    case activity
    case socialPractice
}

enum ShiguangActivityFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case campus = "校园活动"
    case socialPractice = "社会实践"

    var id: Self { self }
}

struct ShiguangPageFilterResult<Item: Sendable>: Sendable {
    let visible: [Item]
    let kindMatchedCount: Int
    let hiddenEndedCount: Int
}

struct ShiguangQuotaInfo: Equatable, Sendable {
    let total: Int?
    let signedUp: Int?
    let remaining: Int?
    let reviewNote: String?
    let extraNotes: [String]

    init(
        total: Int? = nil,
        signedUp: Int? = nil,
        remaining: Int? = nil,
        reviewNote: String? = nil,
        extraNotes: [String] = []
    ) {
        self.total = total
        self.signedUp = signedUp
        self.remaining = remaining
        self.reviewNote = reviewNote
        self.extraNotes = extraNotes
    }

    var hasAny: Bool {
        total != nil || signedUp != nil || remaining != nil || reviewNote != nil || !extraNotes.isEmpty
    }
}

struct ShiguangFormattedDetail: Equatable, Sendable {
    let quota: ShiguangQuotaInfo?
    let body: String?
}

struct ShiguangOrderedField: Identifiable, Equatable, Sendable {
    let label: String
    let value: String

    var id: String { label }
}

enum ShiguangActivityTiming {
    private static let statusKeys = ["活动状态", "状态", "进行状态", "活动进度"]
    private static let endedStatusValues: Set<String> = ["已结束", "活动已结束", "已完结", "已取消", "已关闭"]
    private static let eventTimeKeys = ["活动时间", "起止时间", "活动起止时间"]
    private static let explicitEndKeys = ["结束时间", "活动结束时间"]

    private static let datePattern = "(?:\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}|\\d{4}年\\d{1,2}月\\d{1,2}日)"
    private static let shortDatePattern = "(?:\\d{1,2}[-/.]\\d{1,2}|\\d{1,2}月\\d{1,2}日)"
    private static let timePattern = "(?:[01]?\\d|2[0-3])[:：][0-5]\\d(?:[:：][0-5]\\d)?"
    private static let sepPattern = "(?:至|到|-{1,2}|[~～—–]{1,2})"

    private static let dateTokenRegex = try! NSRegularExpression(pattern: datePattern)
    private static let dateTimeRangeRegex = try! NSRegularExpression(
        pattern: "^\\s*(\(datePattern))(?:\\s+|T)(\(timePattern))\\s*\(sepPattern)\\s*(?:(\(datePattern)|\(shortDatePattern))(?:\\s+|T)?)?(\(timePattern))(.*)$"
    )
    private static let dateOnlyRangeRegex = try! NSRegularExpression(
        pattern: "^\\s*(\(datePattern))(?:(?:\\s+|T)(\(timePattern)))?\\s*\(sepPattern)\\s*(\(datePattern)|\(shortDatePattern))(.*)$"
    )
    private static let dateTimeTailAllowedRegex = try! NSRegularExpression(pattern: "^(?:$|\\s+.*|[（(【,，;；].*)$")
    private static let dateOnlyTailAllowedRegex = try! NSRegularExpression(pattern: "^(?:$|\\s*(?:[（(【,，;；].*|[^\\d\\s:：].*))$")
    private static let explicitEndTimeRegex = try! NSRegularExpression(pattern: "^\\s*(\(datePattern))(?:\\s+|T)(\(timePattern))\\s*$")
    private static let explicitEndDateRegex = try! NSRegularExpression(pattern: "^\\s*(\(datePattern))\\s*$")
    private static let numberRegex = try! NSRegularExpression(pattern: "\\d+")
    private static let timeSplitRegex = try! NSRegularExpression(pattern: "[:：]")

    private static let shanghaiCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    static func filter<Item: Sendable>(
        items: [Item],
        kind: (Item) -> ShiguangItemKind,
        fields: (Item) -> [String: String],
        filter: ShiguangActivityFilter,
        hideEnded: Bool,
        now: Date = Date()
    ) -> ShiguangPageFilterResult<Item> {
        let kindMatched = items.filter { item in
            switch filter {
            case .all:
                return true
            case .campus:
                return kind(item) == .activity
            case .socialPractice:
                return kind(item) == .socialPractice
            }
        }
        guard hideEnded else {
            return ShiguangPageFilterResult(
                visible: kindMatched,
                kindMatchedCount: kindMatched.count,
                hiddenEndedCount: 0
            )
        }
        let visible = kindMatched.filter { !hasExplicitlyEnded(fields: fields($0), now: now) }
        return ShiguangPageFilterResult(
            visible: visible,
            kindMatchedCount: kindMatched.count,
            hiddenEndedCount: kindMatched.count - visible.count
        )
    }

    static func hasExplicitlyEnded(fields: [String: String], now: Date = Date()) -> Bool {
        if statusKeys.contains(where: { key in
            guard let raw = fields[key] else { return false }
            return endedStatusValues.contains(normalizeSpaces(raw).trimmingCharacters(in: .whitespaces))
        }) {
            return true
        }
        let eventEnd = eventTimeKeys.lazy.compactMap { fields[$0].flatMap(eventRangeEnd) }.first
        let explicitEnd = explicitEndKeys.lazy.compactMap { fields[$0].flatMap(explicitEndDate) }.first
        guard let end = eventEnd ?? explicitEnd else { return false }
        return end < now
    }

    private static func eventRangeEnd(_ raw: String) -> Date? {
        let value = normalizeSpaces(raw)
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)

        if let match = dateTimeRangeRegex.firstMatch(in: value, range: fullRange),
           let startDateText = group(1, in: match, of: value),
           let startTimeText = group(2, in: match, of: value),
           let endTimeText = group(4, in: match, of: value) {
            let tail = group(5, in: match, of: value) ?? ""
            guard matches(dateTimeTailAllowedRegex, tail), !contains(dateTokenRegex, tail) else { return nil }
            guard let startDate = parseDate(startDateText),
                  let startTime = parseTime(startTimeText),
                  let endTime = parseTime(endTimeText) else { return nil }
            let endDate: (year: Int, month: Int, day: Int)
            if let endDateText = group(3, in: match, of: value) {
                guard let parsedEnd = parseEndDate(endDateText, startYear: startDate.year) else { return nil }
                endDate = parsedEnd
            } else {
                endDate = startDate
            }
            guard let start = makeDate(year: startDate.year, month: startDate.month, day: startDate.day,
                                       hour: startTime.hour, minute: startTime.minute, second: startTime.second),
                  let end = makeDate(year: endDate.year, month: endDate.month, day: endDate.day,
                                     hour: endTime.hour, minute: endTime.minute, second: endTime.second),
                  end >= start else { return nil }
            return end
        }

        if let match = dateOnlyRangeRegex.firstMatch(in: value, range: fullRange),
           let startDateText = group(1, in: match, of: value),
           let endDateText = group(3, in: match, of: value) {
            let tail = group(4, in: match, of: value) ?? ""
            guard matches(dateOnlyTailAllowedRegex, tail), !contains(dateTokenRegex, tail) else { return nil }
            guard let startDate = parseDate(startDateText) else { return nil }
            if let startTimeText = group(2, in: match, of: value), parseTime(startTimeText) == nil { return nil }
            guard let endDate = parseEndDate(endDateText, startYear: startDate.year),
                  let startDay = makeDate(year: startDate.year, month: startDate.month, day: startDate.day,
                                          hour: 0, minute: 0, second: 0),
                  let endDay = makeDate(year: endDate.year, month: endDate.month, day: endDate.day,
                                        hour: 23, minute: 59, second: 59, nanosecond: 999_000_000),
                  endDay >= startDay else { return nil }
            return endDay
        }

        return nil
    }

    private static func explicitEndDate(_ raw: String) -> Date? {
        let value = normalizeSpaces(raw)
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)

        if let match = explicitEndTimeRegex.firstMatch(in: value, range: fullRange),
           let dateText = group(1, in: match, of: value),
           let timeText = group(2, in: match, of: value),
           let date = parseDate(dateText),
           let time = parseTime(timeText) {
            return makeDate(year: date.year, month: date.month, day: date.day,
                            hour: time.hour, minute: time.minute, second: time.second)
        }

        if let match = explicitEndDateRegex.firstMatch(in: value, range: fullRange),
           let dateText = group(1, in: match, of: value),
           let date = parseDate(dateText) {
            return makeDate(year: date.year, month: date.month, day: date.day,
                            hour: 23, minute: 59, second: 59, nanosecond: 999_000_000)
        }

        return nil
    }

    private static func parseDate(_ value: String) -> (year: Int, month: Int, day: Int)? {
        let parts = extractNumbers(value)
        guard parts.count == 3, (1000...9999).contains(parts[0]) else { return nil }
        guard makeDate(year: parts[0], month: parts[1], day: parts[2], hour: 0, minute: 0, second: 0) != nil else {
            return nil
        }
        return (parts[0], parts[1], parts[2])
    }

    private static func parseEndDate(_ value: String, startYear: Int) -> (year: Int, month: Int, day: Int)? {
        let parts = extractNumbers(value)
        let candidate: (year: Int, month: Int, day: Int)?
        switch parts.count {
        case 3 where (1000...9999).contains(parts[0]):
            candidate = (parts[0], parts[1], parts[2])
        case 2:
            candidate = (startYear, parts[0], parts[1])
        default:
            candidate = nil
        }
        guard let candidate,
              makeDate(year: candidate.year, month: candidate.month, day: candidate.day, hour: 0, minute: 0, second: 0) != nil else {
            return nil
        }
        return candidate
    }

    private static func parseTime(_ value: String) -> (hour: Int, minute: Int, second: Int)? {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        let separated = timeSplitRegex.stringByReplacingMatches(in: value, range: range, withTemplate: ":")
        let rawParts = separated.split(separator: ":")
        let parts = rawParts.compactMap { Int($0) }
        guard parts.count == rawParts.count else { return nil }
        let hour: Int
        let minute: Int
        let second: Int
        switch parts.count {
        case 2:
            (hour, minute, second) = (parts[0], parts[1], 0)
        case 3:
            (hour, minute, second) = (parts[0], parts[1], parts[2])
        default:
            return nil
        }
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        return (hour, minute, second)
    }

    private static func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int,
        nanosecond: Int = 0
    ) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        var components = DateComponents()
        components.calendar = shanghaiCalendar
        components.timeZone = shanghaiCalendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        components.nanosecond = nanosecond
        guard let date = shanghaiCalendar.date(from: components) else { return nil }
        let roundTrip = shanghaiCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day,
              roundTrip.hour == hour, roundTrip.minute == minute, roundTrip.second == second else {
            return nil
        }
        return date
    }

    private static func extractNumbers(_ value: String) -> [Int] {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return numberRegex.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).flatMap { Int(value[$0]) }
        }
    }

    private static func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range)?.range == range
    }

    private static func contains(_ regex: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    private static func group(_ index: Int, in match: NSTextCheckingResult, of value: String) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: value) else { return nil }
        return String(value[swiftRange])
    }

    private static func normalizeSpaces(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{3000}", with: " ")
    }
}

enum ShiguangDetailFormatter {
    private static let fieldAliases: [String: String] = [
        "地点": "活动地点",
        "分类": "活动分类",
    ]

    private static let templateStatusLabels: Set<String> = [
        "活动报名中",
        "活动进行中",
        "活动已结束",
        "报名未开始",
        "报名已结束",
        "活动未开始",
        "待开始",
        "进行中",
        "已结束",
    ]

    private static let countdownPlaceholderRegex = try! NSRegularExpression(
        pattern: "^(?:距(?:报名|活动)(?:开始|结束)还有)?\\s*天\\s*时\\s*分\\s*秒\\s*$"
    )
    private static let reviewNoteRegex = try! NSRegularExpression(
        pattern: "^(?:报名)?(?:需审核|需要审核|无需审核|免审核|自动审核)$"
    )
    private static let totalQuotaRegex = try! NSRegularExpression(pattern: "总名额\\s*(\\d+)\\s*人")
    private static let signedUpQuotaRegex = try! NSRegularExpression(pattern: "已报名\\s*(\\d+)\\s*人")
    private static let remainingQuotaRegex = try! NSRegularExpression(pattern: "(?:仅余|剩余)\\s*(\\d+)\\s*(?:名额|人)")
    private static let fullQuotaRegex = try! NSRegularExpression(pattern: "名额已满|已满员")
    private static let unlimitedQuotaRegex = try! NSRegularExpression(pattern: "名额不限|不限名额|人数不限|不限人数")
    private static let quotaClauseCombinedRegex = try! NSRegularExpression(
        pattern: "总名额\\s*\\d+\\s*人|已报名\\s*\\d+\\s*人|(?:仅余|剩余)\\s*\\d+\\s*(?:名额|人)|名额已满|已满员|名额不限|不限名额|人数不限|不限人数"
    )
    private static let quotaPunctuationRegex = try! NSRegularExpression(pattern: "[，,。；;、\\s]+")
    private static let lineSplitRegex = try! NSRegularExpression(pattern: "\\r\\n|\\n|\\r")

    static func mergeFields(
        selected: [ShiguangOrderedField],
        detail: [ShiguangOrderedField]
    ) -> [ShiguangOrderedField] {
        var order: [String] = []
        var values: [String: String] = [:]

        func setValue(_ value: String, forKey key: String) {
            if values[key] == nil {
                order.append(key)
            }
            values[key] = value
        }

        func removeKey(_ key: String) {
            values.removeValue(forKey: key)
            order.removeAll { $0 == key }
        }

        for field in selected {
            let key = field.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            setValue(value, forKey: key)
        }

        for field in detail {
            let key = field.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !value.isEmpty else { continue }
            if let canonical = fieldAliases[key], values[canonical] != nil {
                setValue(value, forKey: canonical)
                removeKey(key)
            } else {
                if let alias = fieldAliases.first(where: { $0.value == key })?.key {
                    removeKey(alias)
                }
                setValue(value, forKey: key)
            }
        }

        for (alias, canonical) in fieldAliases where values[canonical] != nil {
            removeKey(alias)
        }

        return order.compactMap { key in
            values[key].map { ShiguangOrderedField(label: key, value: $0) }
        }
    }

    static func parseDescription(_ raw: String?) -> ShiguangFormattedDetail {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ShiguangFormattedDetail(quota: nil, body: nil)
        }

        let normalizedRaw = raw
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{3000}", with: " ")
        let lines = splitLines(normalizedRaw).map { $0.trimmingCharacters(in: .whitespaces) }

        let distinctTemplateLabels = Set(lines.filter { templateStatusLabels.contains($0) })
        let isMultiStateTemplate = lines.contains(where: { fullMatch(countdownPlaceholderRegex, in: $0) })
            || distinctTemplateLabels.count >= 2

        var total: Int?
        var signedUp: Int?
        var remaining: Int?
        var reviewNote: String?
        var sawFull = false
        var extraNotes: [String] = []
        var bodyLines: [String] = []

        for line in lines {
            if line.isEmpty {
                if let last = bodyLines.last, !last.isEmpty {
                    bodyLines.append("")
                }
                continue
            }
            if fullMatch(countdownPlaceholderRegex, in: line) { continue }
            if isMultiStateTemplate && templateStatusLabels.contains(line) { continue }
            if fullMatch(reviewNoteRegex, in: line) {
                reviewNote = line
                continue
            }

            let lineRange = NSRange(line.startIndex..<line.endIndex, in: line)
            let stripped = quotaClauseCombinedRegex.stringByReplacingMatches(in: line, range: lineRange, withTemplate: "")
            let strippedRange = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
            let residual = quotaPunctuationRegex.stringByReplacingMatches(in: stripped, range: strippedRange, withTemplate: "")
            if stripped != line && residual.isEmpty {
                if let value = firstInt(totalQuotaRegex, in: line) { total = value }
                if let value = firstInt(signedUpQuotaRegex, in: line) { signedUp = value }
                if let value = firstInt(remainingQuotaRegex, in: line) { remaining = value }
                if hasMatch(fullQuotaRegex, in: line) { sawFull = true }
                if hasMatch(unlimitedQuotaRegex, in: line), !extraNotes.contains("名额不限") {
                    extraNotes.append("名额不限")
                }
                continue
            }
            bodyLines.append(line)
        }

        if total == nil, let signedUp, let remaining {
            total = signedUp + remaining
        }
        if remaining == nil, let total, let signedUp {
            remaining = max(0, total - signedUp)
        }
        if sawFull && remaining == nil {
            if total != nil {
                remaining = 0
            } else if !extraNotes.contains("名额已满") {
                extraNotes.append("名额已满")
            }
        }

        while bodyLines.last?.isEmpty == true {
            bodyLines.removeLast()
        }

        let candidateQuota = ShiguangQuotaInfo(
            total: total,
            signedUp: signedUp,
            remaining: remaining,
            reviewNote: reviewNote,
            extraNotes: extraNotes
        )
        let joinedBody = bodyLines.joined(separator: "\n")
        let body = joinedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : joinedBody
        return ShiguangFormattedDetail(quota: candidateQuota.hasAny ? candidateQuota : nil, body: body)
    }

    private static func splitLines(_ value: String) -> [String] {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        var result: [String] = []
        var cursor = value.startIndex
        for match in lineSplitRegex.matches(in: value, range: range) {
            guard let swiftRange = Range(match.range, in: value) else { continue }
            result.append(String(value[cursor..<swiftRange.lowerBound]))
            cursor = swiftRange.upperBound
        }
        result.append(String(value[cursor...]))
        return result
    }

    private static func fullMatch(_ regex: NSRegularExpression, in value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range)?.range == range
    }

    private static func hasMatch(_ regex: NSRegularExpression, in value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    private static func firstInt(_ regex: NSRegularExpression, in value: String) -> Int? {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              let swiftRange = Range(match.range(at: 1), in: value) else { return nil }
        return Int(value[swiftRange])
    }
}
