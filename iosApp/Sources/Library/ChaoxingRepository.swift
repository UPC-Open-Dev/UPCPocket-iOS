import CryptoKit
import Foundation

enum ChaoxingSeatKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case seat
    case seatengine

    var id: String { rawValue }
    var api: String { rawValue }

    var campusLabel: String {
        switch self {
        case .seat: "古镇口东区"
        case .seatengine: "求是"
        }
    }

    var officialURL: URL {
        switch self {
        case .seat: LibraryBranch.guzhenkouEast.reservationURL
        case .seatengine: LibraryBranch.qiushi.reservationURL
        }
    }

    var hiddenSystem: String { "chaoxing-\(api)" }

    var hiddenBuilding: String {
        switch self {
        case .seat: "e32f8fbde51f9dba:4197453"
        case .seatengine: "e32f8fbde51f9dba:4258"
        }
    }
}

struct ChaoxingUser: Equatable, CustomStringConvertible, Sendable {
    let sno: String

    var description: String { "ChaoxingUser(sno=<redacted>)" }
}

struct ChaoxingSeatRoom: Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let floor: String
    let capacity: Int
    let usedCount: Int?
    let startMinute: Int
    let endMinute: Int
}

struct ChaoxingSeatRoomPage: Equatable, Sendable {
    let rooms: [ChaoxingSeatRoom]
    let totalRow: Int
    let totalPage: Int
}

struct ChaoxingSeatPlace: Equatable, Identifiable, Sendable {
    var id: String { seatNum }
    let seatNum: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let rotate: Double
}

struct ChaoxingSeatRoomDetail: Equatable, Sendable {
    let roomId: Int
    let name: String
    let capacity: Int
    let timeUnit: Int
    let startMinute: Int
    let endMinute: Int
    let places: [ChaoxingSeatPlace]
    let disabledSeatNums: Set<String>
    let seatRulesKnown: Bool
    let minDurationMinutes: Int?
    let maxDurationMinutes: Int?
    let closed: Bool

    var hasCompleteSeats: Bool {
        seatRulesKnown &&
            capacity > 0 &&
            places.count == capacity &&
            Set(places.map(\.seatNum)).count == capacity
    }
}

struct ChaoxingTimeInterval: Equatable, Identifiable, Sendable {
    var id: String { "\(startMinute)-\(endMinute)" }
    let startMinute: Int
    let endMinute: Int
}

enum ChaoxingReservationResult: Equatable, Sendable {
    case success(seatNum: String, day: String)
    case rejected(String)
    case interactionRequired(String)
    case unknown(String)
}

enum ChaoxingError: Error, Equatable, Sendable {
    case sessionExpired
    case rateLimited
    case upstream(Int)
    case protocolError(String)
    case network
}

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

enum ChaoxingProtocol {
    private static let weekdayKeys = ["mon", "tues", "wed", "thur", "fri", "sat", "sun"]

    static func parseIdentity(html: String) throws -> ChaoxingUser {
        guard let raw = extractJSONObject(in: html, afterMarker: "userLoginInfo") else {
            throw ChaoxingError.protocolError("登录页缺少 userLoginInfo")
        }
        guard let root = parseJSONObject(raw) else {
            throw ChaoxingError.protocolError("userLoginInfo 不是 JSON")
        }
        guard let user = root["userInfo"] as? [String: Any] else {
            throw ChaoxingError.protocolError("userLoginInfo 缺少 userInfo")
        }
        guard let sno = nonBlankString(user["sno"]) else {
            throw ChaoxingError.protocolError("userInfo 缺少 sno")
        }
        return ChaoxingUser(sno: sno)
    }

    static func parseSeatRooms(body: String, kind _: ChaoxingSeatKind, date: String) throws -> ChaoxingSeatRoomPage {
        let data = try objectData(body)
        guard let list = data["seatRoomList"] as? [Any] else {
            throw ChaoxingError.protocolError("座位响应缺少 seatRoomList")
        }
        guard let day = ChaoxingSeatTimes.parseDate(date) else {
            throw ChaoxingError.protocolError("日期格式不合法")
        }
        var rooms: [ChaoxingSeatRoom] = []
        rooms.reserveCapacity(list.count)
        for item in list {
            guard let obj = item as? [String: Any],
                  let id = intValue(obj["id"]) else { continue }
            guard let hours = hours(container: obj["seatSpecialTime"] as? [String: Any], day: day)
                ?? hours(container: obj["seatEngineSpecialTime"] as? [String: Any], day: day) else {
                continue
            }
            let joined = [
                nonBlankString(obj["firstLevelName"]),
                nonBlankString(obj["secondLevelName"]),
                nonBlankString(obj["thirdLevelName"]),
            ].compactMap { $0 }.joined(separator: "-")
            let name = joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "区域 \(id)" : joined
            rooms.append(ChaoxingSeatRoom(
                id: id,
                name: name,
                floor: nonBlankString(obj["secondLevelName"]) ?? "",
                capacity: intValue(obj["capacity"]) ?? 0,
                usedCount: intValue(obj["curUsedCount"]),
                startMinute: hours.start,
                endMinute: hours.end
            ))
        }
        return ChaoxingSeatRoomPage(
            rooms: rooms,
            totalRow: intValue(data["totalRow"]) ?? rooms.count,
            totalPage: intValue(data["totalPage"]) ?? 1
        )
    }

    static func parseSeatRoomDetail(
        body: String,
        date: String,
        expectedRoomId: Int
    ) throws -> ChaoxingSeatRoomDetail {
        let data = try objectData(body)
        guard let config = data["seatConfig"] as? [String: Any] else {
            throw ChaoxingError.protocolError("房间详情缺少 seatConfig")
        }
        guard let room = data["seatRoom"] as? [String: Any] else {
            throw ChaoxingError.protocolError("房间详情缺少 seatRoom")
        }
        guard let timeUnit = intValue(config["timeUnit"]), timeUnit > 0 else {
            throw ChaoxingError.protocolError("房间详情缺少 timeUnit")
        }
        guard let day = ChaoxingSeatTimes.parseDate(date) else {
            throw ChaoxingError.protocolError("日期格式不合法")
        }
        guard let hours = hours(container: room["seatSpecialTime"] as? [String: Any], day: day)
            ?? hours(container: room["seatEngineSpecialTime"] as? [String: Any], day: day)
            ?? hours(container: config["commonTimeConfig"] as? [String: Any], day: day) else {
            throw ChaoxingError.protocolError("房间详情缺少开放时段")
        }
        guard let roomId = intValue(room["id"]) else {
            throw ChaoxingError.protocolError("房间详情缺少标识")
        }
        guard roomId == expectedRoomId else {
            throw ChaoxingError.protocolError("房间详情与请求区域不一致")
        }

        let seatRulesKnown = data["seatAttributes"] is [Any]
        var disabledSeatNums: Set<String> = []
        if let attributes = data["seatAttributes"] as? [Any] {
            for item in attributes {
                guard let attr = item as? [String: Any] else {
                    throw ChaoxingError.protocolError("座位属性无效")
                }
                guard let seatNum = nonBlankString(attr["seatNum"]) else {
                    throw ChaoxingError.protocolError("属性缺少座号")
                }
                guard let allowed = intValue(attr["isReserve"]), (0...1).contains(allowed) else {
                    throw ChaoxingError.protocolError("属性缺少可约标记")
                }
                if allowed == 0 { disabledSeatNums.insert(seatNum) }
            }
        }

        let joined = [
            nonBlankString(room["firstLevelName"]),
            nonBlankString(room["secondLevelName"]),
            nonBlankString(room["thirdLevelName"]),
        ].compactMap { $0 }.joined(separator: "-")
        let name = joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "区域 \(roomId)" : joined

        return ChaoxingSeatRoomDetail(
            roomId: roomId,
            name: name,
            capacity: intValue(room["capacity"]) ?? 0,
            timeUnit: timeUnit,
            startMinute: hours.start,
            endMinute: hours.end,
            places: [],
            disabledSeatNums: disabledSeatNums,
            seatRulesKnown: seatRulesKnown,
            minDurationMinutes: try durationMinutes(config, key: "minReserveDuration"),
            maxDurationMinutes: try durationMinutes(config, key: "reserveDuration"),
            closed: intValue(room["isOpen"]) == 1
        )
    }

    static func parseSeatPlaces(body: String) throws -> [ChaoxingSeatPlace] {
        let data = try dataArray(body)
        var places: [ChaoxingSeatPlace] = []
        places.reserveCapacity(data.count)
        var seen: Set<String> = []
        for item in data {
            guard let obj = item as? [String: Any],
                  let seatNum = nonBlankString(obj["seatNum"]),
                  let x = doubleValue(obj["xleft"]),
                  let y = doubleValue(obj["ytop"]),
                  let width = doubleValue(obj["width"]),
                  let height = doubleValue(obj["height"]),
                  width > 0, height > 0 else {
                throw ChaoxingError.protocolError("座位图坐标无效")
            }
            let rawRotate = doubleValue(obj["rotate"]) ?? 0
            let rotate = (rawRotate.truncatingRemainder(dividingBy: 360) + 360)
                .truncatingRemainder(dividingBy: 360)
            guard seen.insert(seatNum).inserted else {
                throw ChaoxingError.protocolError("座位图坐标无效")
            }
            places.append(ChaoxingSeatPlace(
                seatNum: seatNum,
                x: x,
                y: y,
                width: width,
                height: height,
                rotate: rotate
            ))
        }
        return places
    }

    static func parseUsedSeatNums(body: String) throws -> Set<String> {
        let data = try objectData(body)
        guard let list = data["seatReserves"] as? [Any] else {
            throw ChaoxingError.protocolError("已用座位响应缺少 seatReserves")
        }
        var used: Set<String> = []
        for item in list {
            guard let obj = item as? [String: Any] else {
                throw ChaoxingError.protocolError("占用项无效")
            }
            guard let seatNum = nonBlankString(obj["seatNum"]) else {
                throw ChaoxingError.protocolError("占用项缺少座号")
            }
            used.insert(seatNum)
        }
        return used
    }

    static func parseUsedTimes(body: String) throws -> [ChaoxingTimeInterval] {
        let data = try dataArray(body)
        var result: [ChaoxingTimeInterval] = []
        for item in data {
            guard let pair = item as? [Any], pair.count >= 2,
                  let startRaw = int64Value(pair[0]),
                  let endRaw = int64Value(pair[1]) else { continue }
            let startMinute = epochMinute(startRaw)
            let rawEndMinute = epochMinute(endRaw)
            result.append(ChaoxingTimeInterval(
                startMinute: startMinute,
                endMinute: rawEndMinute <= startMinute ? rawEndMinute + 24 * 60 : rawEndMinute
            ))
        }
        return result
    }

    private static func durationMinutes(_ config: [String: Any], key: String) throws -> Int? {
        guard let raw = config[key], !(raw is NSNull) else { return nil }
        guard let value = doubleValue(raw) else {
            if raw is [Any] || raw is [String: Any] { return nil }
            if let str = raw as? String, !str.isEmpty {
                throw ChaoxingError.protocolError("时长规则无效")
            }
            return nil
        }
        guard value.isFinite else { throw ChaoxingError.protocolError("时长规则无效") }
        let minutes = Int(value * 60)
        return minutes > 0 ? minutes : nil
    }

    private static func hours(container: [String: Any]?, day: Date) -> (start: Int, end: Int)? {
        guard let container else { return nil }
        let weekday = ChaoxingSeatTimes.calendar.component(.weekday, from: day) // 1 = Sun .. 7 = Sat
        let key = weekdayKeys[(weekday + 5) % 7]
        guard let start = parseMinute(nonBlankString(container["\(key)StartTime"])),
              let end = parseMinute(nonBlankString(container["\(key)EndTime"])),
              end > start else { return nil }
        return (start, end)
    }

    private static func parseMinute(_ raw: String?) -> Int? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              (1...2).contains(parts[0].count),
              parts[1].count == 2,
              parts[0].allSatisfy(\.isNumber),
              parts[1].allSatisfy(\.isNumber),
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    private static func epochMinute(_ value: Int64) -> Int {
        let seconds: TimeInterval = value > 1_000_000_000_000 ? Double(value) / 1000.0 : Double(value)
        let date = Date(timeIntervalSince1970: seconds)
        let comps = ChaoxingSeatTimes.calendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private static func dataArray(_ body: String) throws -> [Any] {
        let root = try envelope(body)
        guard let data = root["data"] as? [Any] else {
            throw ChaoxingError.protocolError("响应缺少 data 数组")
        }
        return data
    }

    private static func objectData(_ body: String) throws -> [String: Any] {
        let root = try envelope(body)
        guard let data = root["data"] as? [String: Any] else {
            throw ChaoxingError.protocolError("响应缺少 data 对象")
        }
        return data
    }

    private static func envelope(_ body: String) throws -> [String: Any] {
        guard let root = parseJSONObject(body) else {
            throw ChaoxingError.protocolError("响应不是 JSON")
        }
        guard jsonBool(root["success"]) == true else {
            throw ChaoxingError.upstream(200)
        }
        guard root["data"] != nil && !(root["data"] is NSNull) else {
            throw ChaoxingError.protocolError("响应缺少 data")
        }
        return root
    }

    static func parseJSONObject(_ body: String) -> [String: Any]? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    static func jsonBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber else { return nil }
        guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func nonBlankString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        return str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : str
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let doubleVal = number.doubleValue
            guard doubleVal.isFinite, doubleVal == floor(doubleVal),
                  doubleVal >= Double(Int.min), doubleVal <= Double(Int.max) else { return nil }
            return Int(doubleVal)
        }
        if let str = value as? String {
            return Int(str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.int64Value
        }
        if let str = value as? String {
            return Int64(str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        if let str = value as? String {
            guard let d = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    private static func extractJSONObject(in html: String, afterMarker marker: String) -> String? {
        guard let markerRange = html.range(of: marker) else { return nil }
        guard let openBrace = html[markerRange.lowerBound...].firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = openBrace
        while index < html.endIndex {
            let ch = html[index]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(html[openBrace...index])
                    }
                }
            }
            index = html.index(after: index)
        }
        return nil
    }
}

struct ChaoxingSelectSecrets: Equatable, Sendable {
    let submitEnc: String
    let wfwEngineEnc: String
    let riskCheckRequired: Bool
}

enum ChaoxingReservationProtocol {
    private static let submitEncRegex = try! Regex(
        #"id\s*=\s*["']submit_enc["'][^>]*value\s*=\s*["']([^"']+)["']"#
    ).ignoresCase()
    private static let valueFirstSubmitEncRegex = try! Regex(
        #"value\s*=\s*["']([^"']+)["'][^>]*id\s*=\s*["']submit_enc["']"#
    ).ignoresCase()
    private static let wfwEngineEncRegex = try! Regex(
        #"wfwEngineEnc\s*=\s*['"]([^'"]*)['"]"#
    ).ignoresCase()
    private static let riskCheckRegex = try! Regex(
        #"riskCheckOpen\s*[:=]\s*true"#
    ).ignoresCase()

    static func parseSelectPage(html: String) throws -> ChaoxingSelectSecrets {
        let matched = html.firstMatch(of: submitEncRegex)?.output[1].substring
            ?? html.firstMatch(of: valueFirstSubmitEncRegex)?.output[1].substring
        guard let rawSubmit = matched.map(String.init),
              !rawSubmit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              rawSubmit.count <= 512 else {
            throw ChaoxingError.protocolError("选座页缺少或无效 submit_enc")
        }
        let wfw = html.firstMatch(of: wfwEngineEncRegex)?.output[1].substring.map(String.init) ?? ""
        return ChaoxingSelectSecrets(
            submitEnc: rawSubmit,
            wfwEngineEnc: wfw,
            riskCheckRequired: html.contains(riskCheckRegex)
        )
    }

    static func enc(
        kind: ChaoxingSeatKind,
        deptIdEnc: String,
        roomId: Int,
        day: String,
        startTime: String,
        endTime: String,
        seatNum: String,
        submitEnc: String,
        wfwEngineEnc: String
    ) -> String {
        let params = orderedParams(
            kind: kind,
            deptIdEnc: deptIdEnc,
            roomId: roomId,
            day: day,
            startTime: startTime,
            endTime: endTime,
            seatNum: seatNum,
            wfwEngineEnc: wfwEngineEnc
        )
        var canonical = ""
        for (key, value) in params {
            canonical += "[\(key)=\(value)]"
        }
        canonical += "[\(submitEnc)]"
        let digest = Insecure.MD5.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func submitParams(
        kind: ChaoxingSeatKind,
        deptIdEnc: String,
        roomId: Int,
        day: String,
        startTime: String,
        endTime: String,
        seatNum: String,
        submitEnc: String,
        wfwEngineEnc: String
    ) -> [(String, String)] {
        var params = orderedParams(
            kind: kind,
            deptIdEnc: deptIdEnc,
            roomId: roomId,
            day: day,
            startTime: startTime,
            endTime: endTime,
            seatNum: seatNum,
            wfwEngineEnc: wfwEngineEnc
        )
        let signature = enc(
            kind: kind,
            deptIdEnc: deptIdEnc,
            roomId: roomId,
            day: day,
            startTime: startTime,
            endTime: endTime,
            seatNum: seatNum,
            submitEnc: submitEnc,
            wfwEngineEnc: wfwEngineEnc
        )
        params.append(("enc", signature))
        return params
    }

    private static func orderedParams(
        kind: ChaoxingSeatKind,
        deptIdEnc: String,
        roomId: Int,
        day: String,
        startTime: String,
        endTime: String,
        seatNum: String,
        wfwEngineEnc: String
    ) -> [(String, String)] {
        var list: [(String, String)] = []
        if kind == .seat { list.append(("deptIdEnc", deptIdEnc)) }
        list.append(("roomId", "\(roomId)"))
        list.append(("day", day))
        list.append(("startTime", startTime))
        list.append(("endTime", endTime))
        list.append(("seatNum", seatNum))
        list.append(("captcha", ""))
        list.append(("wyToken", ""))
        if kind == .seatengine { list.append(("wfwEngineEnc", wfwEngineEnc)) }
        return list
    }

    static func parseSubmitResponse(body: String, seatNum: String, day: String) -> ChaoxingReservationResult {
        let unknown = ChaoxingReservationResult.unknown(ChaoxingSeatTimes.unknownSubmissionMessage)
        guard let root = ChaoxingProtocol.parseJSONObject(body) else { return unknown }
        guard let success = ChaoxingProtocol.jsonBool(root["success"]) else { return unknown }

        var message: String?
        if let rawMsg = root["msg"] {
            guard let msgStr = rawMsg as? String else { return unknown }
            message = msgStr.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let rawData = root["data"], !(rawData is NSNull) {
            guard let dataObj = rawData as? [String: Any] else { return unknown }
            if let rawReserve = dataObj["seatReserve"] {
                guard let reserve = rawReserve as? [String: Any] else { return unknown }
                if let val = reserve["seatNum"] {
                    guard let s = val as? String, s == seatNum else { return unknown }
                }
                if let val = reserve["day"] {
                    guard let d = val as? String, d == day else { return unknown }
                }
            }
        }

        if success { return .success(seatNum: seatNum, day: day) }
        guard let msg = message, !msg.isEmpty else { return unknown }
        if msg.contains("验证码") || msg.contains("安全验证") || msg.localizedCaseInsensitiveContains("captcha") {
            return .interactionRequired("学校要求安全验证；请在官方页完成本次预约。")
        }
        return .rejected(msg)
    }
}

protocol ChaoxingClient: Sendable {
    func identity(cookieHeader: String) async throws -> ChaoxingUser
    func seatRooms(kind: ChaoxingSeatKind, cookieHeader: String, date: String) async throws -> ChaoxingSeatRoomPage
    func seatRoomDetail(kind: ChaoxingSeatKind, cookieHeader: String, roomId: Int, date: String) async throws -> ChaoxingSeatRoomDetail
    func usedSeatNums(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        startMinute: Int,
        endMinute: Int,
        date: String
    ) async throws -> Set<String>
    func usedTimes(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        seatNum: String,
        date: String
    ) async throws -> [ChaoxingTimeInterval]
    func submitReservation(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String,
        startMinute: Int,
        endMinute: Int,
        seatNum: String,
        beforePost: @Sendable () async -> Bool
    ) async throws -> ChaoxingReservationResult
}

private final class ChaoxingRedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class LiveChaoxingRepository: ChaoxingClient, @unchecked Sendable {
    private static let fidEnc = "e32f8fbde51f9dba"
    private static let seatId = "4258"
    private static let seatMappId = "4197453"
    private static let maxResponseBytes = 2 * 1024 * 1024
    private static let formAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_~"
    )

    private let session: URLSession
    private let delegate = ChaoxingRedirectBlocker()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    func identity(cookieHeader: String) async throws -> ChaoxingUser {
        let url = "https://office.chaoxing.com/front/third/apps/seat/index?" + formQuery([
            ("fidEnc", Self.fidEnc),
            ("mappId", Self.seatMappId),
        ])
        let html = try await read(cookieHeader: cookieHeader, urlString: url)
        return try ChaoxingProtocol.parseIdentity(html: html)
    }

    func seatRooms(kind: ChaoxingSeatKind, cookieHeader: String, date: String) async throws -> ChaoxingSeatRoomPage {
        var params: [(String, String)] = [
            ("time", ""),
            ("cpage", "1"),
            ("pageSize", "100"),
            ("firstLevelName", ""),
            ("secondLevelName", ""),
            ("thirdLevelName", ""),
            ("day", date),
            ("deptIdEnc", Self.fidEnc),
        ]
        if kind == .seatengine { params.append(("seatId", Self.seatId)) }
        let url = "https://office.chaoxing.com/data/apps/\(kind.api)/room/list?" + formQuery(params)
        let body = try await read(cookieHeader: cookieHeader, urlString: url)
        return try ChaoxingProtocol.parseSeatRooms(body: body, kind: kind, date: date)
    }

    func seatRoomDetail(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String
    ) async throws -> ChaoxingSeatRoomDetail {
        let info = try await read(
            cookieHeader: cookieHeader,
            urlString: "https://office.chaoxing.com/data/apps/\(kind.api)/room/info",
            formParams: [
                ("id", "\(roomId)"),
                ("fidEnc", Self.fidEnc),
            ]
        )
        let detail = try ChaoxingProtocol.parseSeatRoomDetail(body: info, date: date, expectedRoomId: roomId)
        let mapBody = try await read(
            cookieHeader: cookieHeader,
            urlString: "https://office.chaoxing.com/data/apps/\(kind.api)/getdrawseat?" + formQuery([
                ("id", "\(roomId)"),
            ])
        )
        let places = try ChaoxingProtocol.parseSeatPlaces(body: mapBody)
        return ChaoxingSeatRoomDetail(
            roomId: detail.roomId,
            name: detail.name,
            capacity: detail.capacity,
            timeUnit: detail.timeUnit,
            startMinute: detail.startMinute,
            endMinute: detail.endMinute,
            places: places,
            disabledSeatNums: detail.disabledSeatNums,
            seatRulesKnown: detail.seatRulesKnown,
            minDurationMinutes: detail.minDurationMinutes,
            maxDurationMinutes: detail.maxDurationMinutes,
            closed: detail.closed
        )
    }

    func usedSeatNums(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        startMinute: Int,
        endMinute: Int,
        date: String
    ) async throws -> Set<String> {
        var params: [(String, String)] = [
            ("roomId", "\(roomId)"),
            ("startTime", ChaoxingSeatTimes.formatMinute(startMinute)),
            ("endTime", ChaoxingSeatTimes.formatMinute(endMinute)),
            ("day", date),
        ]
        if kind == .seatengine {
            params.append(("seatId", Self.seatId))
        } else {
            params.append(("fidEnc", Self.fidEnc))
        }
        let body = try await read(
            cookieHeader: cookieHeader,
            urlString: "https://office.chaoxing.com/data/apps/\(kind.api)/getusedseatnums?" + formQuery(params)
        )
        return try ChaoxingProtocol.parseUsedSeatNums(body: body)
    }

    func usedTimes(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        seatNum: String,
        date: String
    ) async throws -> [ChaoxingTimeInterval] {
        var params: [(String, String)] = [
            ("roomId", "\(roomId)"),
            ("seatNum", seatNum),
            ("day", date),
        ]
        if kind == .seatengine {
            params.append(("seatId", Self.seatId))
        } else {
            params.append(("fidEnc", Self.fidEnc))
        }
        let body = try await read(
            cookieHeader: cookieHeader,
            urlString: "https://office.chaoxing.com/data/apps/\(kind.api)/getusedtimes?" + formQuery(params)
        )
        return try ChaoxingProtocol.parseUsedTimes(body: body)
    }

    func submitReservation(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String,
        startMinute: Int,
        endMinute: Int,
        seatNum: String,
        beforePost: @Sendable () async -> Bool
    ) async throws -> ChaoxingReservationResult {
        var selectParams: [(String, String)] = [
            ("id", "\(roomId)"),
            ("deptIdEnc", Self.fidEnc),
            ("fidEnc", Self.fidEnc),
            ("day", date),
        ]
        if kind == .seatengine { selectParams.append(("seatId", Self.seatId)) }

        let secrets: ChaoxingSelectSecrets
        do {
            let html = try await read(
                cookieHeader: cookieHeader,
                urlString: "https://office.chaoxing.com/front/third/apps/\(kind.api)/select?" + formQuery(selectParams)
            )
            secrets = try ChaoxingReservationProtocol.parseSelectPage(html: html)
        } catch ChaoxingError.sessionExpired {
            throw ChaoxingError.sessionExpired
        } catch ChaoxingError.network {
            return .rejected("提交前检查失败，未提交，请重试。")
        }

        if secrets.riskCheckRequired {
            return .interactionRequired("学校要求安全验证；请在官方页完成本次预约。")
        }
        if kind == .seatengine && secrets.wfwEngineEnc.count > 256 {
            return .rejected("选座页校验字段异常，未提交。")
        }

        let params = ChaoxingReservationProtocol.submitParams(
            kind: kind,
            deptIdEnc: Self.fidEnc,
            roomId: roomId,
            day: date,
            startTime: ChaoxingSeatTimes.formatMinute(startMinute),
            endTime: ChaoxingSeatTimes.formatMinute(endMinute),
            seatNum: seatNum,
            submitEnc: secrets.submitEnc,
            wfwEngineEnc: secrets.wfwEngineEnc
        )
        guard await beforePost() else {
            return .rejected("登录或选择已变化，未重复提交。")
        }

        do {
            let response = try await execute(
                cookieHeader: cookieHeader,
                urlString: "https://office.chaoxing.com/data/apps/\(kind.api)/submit",
                formParams: params
            )
            if !(200...299).contains(response.status) {
                return .unknown(ChaoxingSeatTimes.unknownSubmissionMessage)
            }
            return ChaoxingReservationProtocol.parseSubmitResponse(body: response.body, seatNum: seatNum, day: date)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .unknown(ChaoxingSeatTimes.unknownSubmissionMessage)
        }
    }

    private func read(
        cookieHeader: String,
        urlString: String,
        formParams: [(String, String)]? = nil
    ) async throws -> String {
        let response = try await execute(cookieHeader: cookieHeader, urlString: urlString, formParams: formParams)
        if [401, 403, 302, 303].contains(response.status) { throw ChaoxingError.sessionExpired }
        if response.status == 429 { throw ChaoxingError.rateLimited }
        guard (200...299).contains(response.status) else { throw ChaoxingError.upstream(response.status) }
        return response.body
    }

    private func execute(
        cookieHeader: String,
        urlString: String,
        formParams: [(String, String)]? = nil
    ) async throws -> (status: Int, body: String) {
        let url = try validatedURL(urlString)
        var request = URLRequest(url: url)
        request.httpMethod = formParams == nil ? "GET" : "POST"
        request.setValue("application/json, text/html;q=0.9", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        let trimmedCookie = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCookie.isEmpty {
            request.setValue(trimmedCookie, forHTTPHeaderField: "Cookie")
        }
        if let formParams {
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(formQuery(formParams).utf8)
        }

        let data: Data
        let urlResponse: URLResponse
        do {
            (data, urlResponse) = try await session.data(for: request)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ChaoxingError.network
        }

        guard let http = urlResponse as? HTTPURLResponse else {
            throw ChaoxingError.protocolError("非 HTTP 响应")
        }
        guard data.count <= Self.maxResponseBytes else {
            throw ChaoxingError.protocolError("学校响应过大")
        }
        let body = String(data: data, encoding: .utf8) ?? ""
        return (http.statusCode, body)
    }

    private func validatedURL(_ raw: String) throws -> URL {
        guard let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(),
              host == "office.chaoxing.com" else {
            throw ChaoxingError.protocolError("非法 Chaoxing URL")
        }
        let path = components.path
        let allowed = path.hasPrefix("/data/apps/seat/") ||
            path.hasPrefix("/data/apps/seatengine/") ||
            path == "/front/third/apps/seat/index" ||
            path == "/front/third/apps/seatengine/index" ||
            path == "/front/third/apps/seat/select" ||
            path == "/front/third/apps/seatengine/select"
        guard allowed, let url = components.url else {
            throw ChaoxingError.protocolError("未允许的 Chaoxing 路径")
        }
        return url
    }

    private func formQuery(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(encodeFormComponent($0.0))=\(encodeFormComponent($0.1))" }
            .joined(separator: "&")
    }

    private func encodeFormComponent(_ value: String) -> String {
        value.replacingOccurrences(of: " ", with: "+")
            .addingPercentEncoding(withAllowedCharacters: Self.formAllowedCharacters) ?? value
    }
}
