import Foundation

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

        let stream: URLSession.AsyncBytes
        let urlResponse: URLResponse
        do {
            (stream, urlResponse) = try await session.bytes(for: request)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ChaoxingError.network
        }

        guard let http = urlResponse as? HTTPURLResponse else {
            throw ChaoxingError.protocolError("非 HTTP 响应")
        }
        guard http.expectedContentLength <= Int64(Self.maxResponseBytes) else {
            throw ChaoxingError.protocolError("学校响应过大")
        }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(Int(http.expectedContentLength))
        }
        do {
            for try await byte in stream {
                guard data.count < Self.maxResponseBytes else {
                    throw ChaoxingError.protocolError("学校响应过大")
                }
                data.append(byte)
            }
        } catch let error as ChaoxingError {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ChaoxingError.network
        }

        guard let body = String(data: data, encoding: .utf8) else {
            throw ChaoxingError.protocolError("响应编码无效")
        }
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
