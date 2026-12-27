import Foundation

typealias CourseEvalHTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum CourseEvalApiClientError: Error, Equatable, Sendable {
    case invalidBaseURL
    case insecureBaseURL
}

private final class CourseEvalNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct CreateEvalReviewPayload: Encodable {
    let teacherId: String
    let courseId: String
    let termId: String
    let dimensions: SixDimensions
    let assessmentMode: EvalAssessmentMode?
    let comment: String?
}

private struct UpdateEvalReviewPayload: Encodable {
    let dimensions: SixDimensions
    let assessmentMode: EvalAssessmentMode?
    let comment: String?
}

private struct ReportEvalReviewPayload: Encodable {
    let reasonCode: EvalReportReason
    let note: String
}

private struct CreateGovernancePayload: Encodable {
    let requestType: GovernanceRequestType
    let targetTeacherId: String?
    let targetCourseId: String?
    let targetOfferingId: String?
    let targetReviewId: String?
    let statement: String
    let evidenceSummary: String
}

private struct EvalErrorDetail: Decodable {
    let code: String
    let message: String

    private enum CodingKeys: String, CodingKey { case code, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

private struct EvalErrorEnvelope: Decodable {
    let error: EvalErrorDetail?
    let retryAfterSeconds: Int

    private enum CodingKeys: String, CodingKey { case error, retryAfterSeconds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = try c.decodeIfPresent(EvalErrorDetail.self, forKey: .error)
        retryAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .retryAfterSeconds) ?? 0
    }
}

/// Stateless HTTPS client for the Go course-eval backend (https://eval.upcpocket.cn).
/// Disables redirects, cookies, and caching; sends X-Rating-Version: 2 on review writes.
final class CourseEvalApiClient: Sendable {
    let normalizedBaseURL: String
    private let transport: CourseEvalHTTPTransport

    init(
        baseUrl: String = courseEvalDefaultBaseURL,
        allowInsecureForTests: Bool = false,
        transport: CourseEvalHTTPTransport? = nil
    ) throws {
        let trimmed = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host,
              !host.isEmpty
        else {
            throw CourseEvalApiClientError.invalidBaseURL
        }
        guard scheme == "https" || (allowInsecureForTests && scheme == "http") else {
            throw CourseEvalApiClientError.insecureBaseURL
        }
        normalizedBaseURL = trimmed
        self.transport = transport ?? Self.makeDefaultTransport()
    }

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        return URLSession(configuration: config, delegate: CourseEvalNoRedirectDelegate(), delegateQueue: nil)
    }()

    static func makeDefaultTransport() -> CourseEvalHTTPTransport {
        let session = sharedSession
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        }
    }

    func fetchMeta(ifNoneMatch: String? = nil) async -> CourseEvalMetaResult {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/meta") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let etag = ifNoneMatch?.trimmingCharacters(in: .whitespacesAndNewlines), !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (data, response) = try await transport(request)
            if response.statusCode == 304 {
                return .notModified
            }
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            let meta = try JSONDecoder().decode(CourseEvalMeta.self, from: data)
            return .updated(meta: meta, etag: response.value(forHTTPHeaderField: "ETag") ?? "")
        } catch is URLError {
            return .failure(CourseEvalError(code: "NETWORK_ERROR", message: courseEvalErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(CourseEvalError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    func listTeachers(
        query: String = "",
        collegeId: String = "",
        onlyThisTerm: Bool = false,
        courseOnly: Bool = false,
        page: Int = 0,
        pageSize: Int = 20
    ) async -> CourseEvalResult<TeacherPageResponse> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/teachers") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var items: [URLQueryItem] = []
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty { items.append(URLQueryItem(name: "query", value: trimmedQuery)) }
        let trimmedCollege = collegeId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCollege.isEmpty { items.append(URLQueryItem(name: "collegeId", value: trimmedCollege)) }
        if onlyThisTerm { items.append(URLQueryItem(name: "onlyThisTerm", value: "true")) }
        if courseOnly { items.append(URLQueryItem(name: "courseOnly", value: "true")) }
        items.append(URLQueryItem(name: "page", value: String(max(0, page))))
        items.append(URLQueryItem(name: "pageSize", value: String(min(max(pageSize, 1), 50))))
        components.queryItems = items
        guard let url = components.url else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: TeacherPageResponse.self)
    }

    func getTeacher(teacherId: String) async -> CourseEvalResult<EvalTeacher> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/teachers/\(escapeSegment(teacherId))") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的教师编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: EvalTeacher.self)
    }

    func listTeacherReviews(
        teacherId: String,
        courseId: String = "",
        courseName: String = "",
        termId: String = "",
        page: Int = 0,
        pageSize: Int = 20,
        bearerToken: String? = nil
    ) async -> CourseEvalResult<PublicReviewPageResponse> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/teachers/\(escapeSegment(teacherId))/reviews") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的教师编号"))
        }
        var items: [URLQueryItem] = []
        if !courseId.isEmpty {
            items.append(URLQueryItem(name: "courseId", value: courseId))
        } else {
            let trimmedName = courseName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty { items.append(URLQueryItem(name: "courseName", value: trimmedName)) }
        }
        if !termId.isEmpty { items.append(URLQueryItem(name: "termId", value: termId)) }
        items.append(URLQueryItem(name: "page", value: String(max(0, page))))
        items.append(URLQueryItem(name: "pageSize", value: String(min(max(pageSize, 1), 30))))
        components.queryItems = items
        guard let url = components.url else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: PublicReviewPageResponse.self)
    }

    func fetchChallenge() async -> CourseEvalResult<EvalChallenge> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/challenge") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: EvalChallenge.self)
    }

    func createReview(
        bearerToken: String,
        teacherId: String,
        courseId: String,
        termId: String,
        dimensions: SixDimensions,
        assessmentMode: EvalAssessmentMode? = nil,
        comment: String? = nil,
        powToken: String? = nil,
        powSolution: String? = nil
    ) async -> CourseEvalResult<ReviewWriteResponse> {
        let trimmedComment = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews"),
              let body = try? JSONEncoder().encode(CreateEvalReviewPayload(
                  teacherId: teacherId,
                  courseId: courseId,
                  termId: termId,
                  dimensions: dimensions,
                  assessmentMode: assessmentMode,
                  comment: (trimmedComment?.isEmpty == false) ? trimmedComment : nil
              ))
        else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(String(courseEvalRatingVersion), forHTTPHeaderField: "X-Rating-Version")
        attachPoW(token: powToken, solution: powSolution, to: &request)
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: ReviewWriteResponse.self)
    }

    func updateReview(
        bearerToken: String,
        reviewId: String,
        dimensions: SixDimensions,
        assessmentMode: EvalAssessmentMode? = nil,
        comment: String? = nil,
        powToken: String? = nil,
        powSolution: String? = nil
    ) async -> CourseEvalResult<ReviewWriteResponse> {
        let trimmedComment = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))"),
              let body = try? JSONEncoder().encode(UpdateEvalReviewPayload(
                  dimensions: dimensions,
                  assessmentMode: assessmentMode,
                  comment: (trimmedComment?.isEmpty == false) ? trimmedComment : nil
              ))
        else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(String(courseEvalRatingVersion), forHTTPHeaderField: "X-Rating-Version")
        attachPoW(token: powToken, solution: powSolution, to: &request)
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: ReviewWriteResponse.self)
    }

    func withdrawReview(bearerToken: String, reviewId: String) async -> CourseEvalResult<Void> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))/withdraw") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的评价编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachBearer(bearerToken, to: &request)
        request.httpBody = Data("{}".utf8)
        return await executeUnit(request)
    }

    func listMyReviews(bearerToken: String, page: Int = 0, pageSize: Int = 20) async -> CourseEvalResult<OwnerReviewPageResponse> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/me/reviews") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        components.queryItems = [
            URLQueryItem(name: "page", value: String(max(0, page))),
            URLQueryItem(name: "pageSize", value: String(min(max(pageSize, 1), 50))),
        ]
        guard let url = components.url else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: OwnerReviewPageResponse.self)
    }

    /// Matches Go backend: PUT {} to like, DELETE to unlike.
    func setReviewLike(bearerToken: String, reviewId: String, like: Bool) async -> CourseEvalResult<ReviewLikeResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))/like") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的评价编号"))
        }
        var request = URLRequest(url: url)
        if like {
            request.httpMethod = "PUT"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        } else {
            request.httpMethod = "DELETE"
        }
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: ReviewLikeResponse.self)
    }

    func reportReview(
        bearerToken: String,
        reviewId: String,
        reason: EvalReportReason,
        note: String = "",
        powToken: String? = nil,
        powSolution: String? = nil
    ) async -> CourseEvalResult<ReviewReportResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))/reports"),
              let body = try? JSONEncoder().encode(ReportEvalReviewPayload(
                  reasonCode: reason,
                  note: note.trimmingCharacters(in: .whitespacesAndNewlines)
              ))
        else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachPoW(token: powToken, solution: powSolution, to: &request)
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: ReviewReportResponse.self)
    }

    func createGovernanceRequest(
        bearerToken: String,
        requestType: GovernanceRequestType,
        targetTeacherId: String? = nil,
        targetCourseId: String? = nil,
        targetOfferingId: String? = nil,
        targetReviewId: String? = nil,
        statement: String,
        evidenceSummary: String = "",
        powToken: String? = nil,
        powSolution: String? = nil
    ) async -> CourseEvalResult<GovernanceRequestRecord> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/governance/requests"),
              let body = try? JSONEncoder().encode(CreateGovernancePayload(
                  requestType: requestType,
                  targetTeacherId: targetTeacherId,
                  targetCourseId: targetCourseId,
                  targetOfferingId: targetOfferingId,
                  targetReviewId: targetReviewId,
                  statement: statement.trimmingCharacters(in: .whitespacesAndNewlines),
                  evidenceSummary: evidenceSummary.trimmingCharacters(in: .whitespacesAndNewlines)
              ))
        else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachPoW(token: powToken, solution: powSolution, to: &request)
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: GovernanceRequestRecord.self)
    }

    func listMyGovernanceRequests(bearerToken: String) async -> CourseEvalResult<GovernanceListResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/me/governance/requests") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: GovernanceListResponse.self)
    }

    func withdrawGovernanceRequest(bearerToken: String, requestId: String) async -> CourseEvalResult<Void> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/governance/requests/\(escapeSegment(requestId))/withdraw") else {
            return .failure(CourseEvalError(code: "INVALID_REQUEST", message: "无效的工单编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachBearer(bearerToken, to: &request)
        request.httpBody = Data("{}".utf8)
        return await executeUnit(request)
    }

    private func escapeSegment(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    private func attachBearer(_ token: String?, to request: inout URLRequest) {
        if let token, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func attachPoW(token: String?, solution: String?, to request: inout URLRequest) {
        if let token, !token.isEmpty, let solution, !solution.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-PoW-Token")
            request.setValue(solution, forHTTPHeaderField: "X-PoW-Solution")
        }
    }

    private func executeJSON<T: Decodable & Sendable>(
        _ request: URLRequest,
        as type: T.Type
    ) async -> CourseEvalResult<T> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(T.self, from: data)
            return .success(decoded)
        } catch is URLError {
            return .failure(CourseEvalError(code: "NETWORK_ERROR", message: courseEvalErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(CourseEvalError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private func executeUnit(_ request: URLRequest) async -> CourseEvalResult<Void> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            return .success(())
        } catch is URLError {
            return .failure(CourseEvalError(code: "NETWORK_ERROR", message: courseEvalErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(CourseEvalError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private static func parseError(httpStatus: Int, data: Data) -> CourseEvalError {
        let env = try? JSONDecoder().decode(EvalErrorEnvelope.self, from: data)
        let rawCode = env?.error?.code.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = rawCode.isEmpty ? "HTTP_\(httpStatus)" : rawCode
        let message = courseEvalErrorMessage(code: code, fallback: env?.error?.message ?? "")
        return CourseEvalError(
            code: code,
            message: message,
            retryAfterSeconds: env?.retryAfterSeconds ?? 0,
            httpStatus: httpStatus
        )
    }
}
