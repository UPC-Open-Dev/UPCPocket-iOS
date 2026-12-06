import CryptoKit
import Foundation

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
