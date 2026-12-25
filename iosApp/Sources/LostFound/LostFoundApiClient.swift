import Foundation

typealias LostFoundHTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum LostFoundApiClientError: Error, Equatable, Sendable {
    case invalidBaseURL
    case insecureBaseURL
}

private final class LostFoundNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

private struct LostFoundFeedApiEnvelope: Decodable {
    let items: [LostFoundPostSummary]
    let nextCursor: String

    private enum CodingKeys: String, CodingKey {
        case items, nextCursor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([LostFoundPostSummary].self, forKey: .items) ?? []
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor) ?? ""
    }
}

private struct LostFoundMyPostStatusRequestEnvelope: Encodable {
    let items: [LostFoundMyPostStatusRequestItem]
}

private struct LostFoundMyPostStatusResponseEnvelope: Decodable {
    let items: [LostFoundMyPostStatusItem]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([LostFoundMyPostStatusItem].self, forKey: .items) ?? []
    }
}

private struct LostFoundReportRequestPayload: Encodable {
    let reasonCode: LostFoundReportReason
    let note: String
}

private struct LostFoundErrorDetailPayload: Decodable {
    let code: String
    let message: String

    private enum CodingKeys: String, CodingKey {
        case code, message
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

private struct LostFoundErrorEnvelope: Decodable {
    let error: LostFoundErrorDetailPayload?
    let retryAfterSeconds: Int

    private enum CodingKeys: String, CodingKey {
        case error, retryAfterSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = try c.decodeIfPresent(LostFoundErrorDetailPayload.self, forKey: .error)
        retryAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .retryAfterSeconds) ?? 0
    }
}

/// Stateless HTTPS client for the standalone Go lost-found backend.
/// Disables redirects, cookies, and caching, and never sends school credentials or device identifiers.
final class LostFoundApiClient: Sendable {
    let normalizedBaseURL: String
    private let baseURL: URL
    private let transport: LostFoundHTTPTransport

    init(
        baseUrl: String = lostFoundDefaultBaseURL,
        allowInsecureForTests: Bool = false,
        transport: LostFoundHTTPTransport? = nil
    ) throws {
        let trimmed = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host,
              !host.isEmpty
        else {
            throw LostFoundApiClientError.invalidBaseURL
        }
        guard scheme == "https" || (allowInsecureForTests && scheme == "http") else {
            throw LostFoundApiClientError.insecureBaseURL
        }
        normalizedBaseURL = trimmed
        baseURL = parsed
        self.transport = transport ?? Self.makeDefaultTransport()
    }

    static func makeDefaultTransport() -> LostFoundHTTPTransport {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        let delegate = LostFoundNoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        return { request in
            // Keep delegate strongly retained by session; URLSession retains its delegate until invalidated.
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        }
    }

    func fetchMeta() async -> LostFoundResult<LostFoundMeta> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/meta") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: LostFoundMeta.self)
    }

    func fetchChallenge() async -> LostFoundResult<LostFoundChallenge> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/challenge") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: LostFoundChallenge.self)
    }

    func listPosts(
        type: LostFoundPostType? = nil,
        campus: LostFoundCampus? = nil,
        category: LostFoundCategory? = nil,
        query: String = "",
        cursor: String = "",
        limit: Int = 20
    ) async -> LostFoundResult<LostFoundFeedPage> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/posts") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的服务地址"))
        }
        var queryItems = [URLQueryItem(name: "limit", value: String(min(max(limit, 1), 30)))]
        if let type { queryItems.append(URLQueryItem(name: "type", value: type.rawValue)) }
        if let campus { queryItems.append(URLQueryItem(name: "campus", value: campus.rawValue)) }
        if let category { queryItems.append(URLQueryItem(name: "category", value: category.rawValue)) }
        let trimmedQ = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQ.isEmpty { queryItems.append(URLQueryItem(name: "q", value: trimmedQ)) }
        let trimmedCursor = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCursor.isEmpty { queryItems.append(URLQueryItem(name: "cursor", value: trimmedCursor)) }
        components.queryItems = queryItems
        guard let url = components.url else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        switch await executeJSON(request, as: LostFoundFeedApiEnvelope.self) {
        case .success(let envelope):
            return .success(LostFoundFeedPage(items: envelope.items, nextCursor: envelope.nextCursor))
        case .failure(let error):
            return .failure(error)
        }
    }

    func getPostDetail(postId: String) async -> LostFoundResult<LostFoundPostDetail> {
        let escaped = postId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? postId
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/posts/\(escaped)") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的信息编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: LostFoundPostDetail.self)
    }

    func createPost(
        draft: LostFoundCreateDraft,
        challengeToken: String,
        powSolution: String
    ) async -> LostFoundResult<LostFoundCreateResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/posts") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的服务地址"))
        }
        let payloadObj = LostFoundCreatePayload(
            type: draft.type,
            campus: draft.campus,
            category: draft.category,
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
            location: draft.location.trimmingCharacters(in: .whitespacesAndNewlines),
            contact: draft.contact.trimmingCharacters(in: .whitespacesAndNewlines),
            pickupLocation: draft.type == .found ? draft.pickupLocation.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            occurredAt: draft.occurredAt.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let payloadData: Data
        do {
            payloadData = try JSONEncoder().encode(payloadObj)
        } catch {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "表单编码失败"))
        }

        let boundary = "UPCPocketLF-\(UUID().uuidString)"
        var body = Data()
        func appendString(_ string: String) {
            body.append(Data(string.utf8))
        }

        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"payload\"\r\n")
        appendString("Content-Type: application/json; charset=utf-8\r\n\r\n")
        body.append(payloadData)
        appendString("\r\n")

        for (index, img) in draft.images.enumerated() {
            let safeName = (img.fileName.isEmpty ? "item_\(index + 1).jpg" : img.fileName)
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
            appendString("--\(boundary)\r\n")
            appendString("Content-Disposition: form-data; name=\"images\"; filename=\"\(safeName)\"\r\n")
            appendString("Content-Type: \(img.mimeType)\r\n\r\n")
            body.append(img.data)
            appendString("\r\n")
        }
        appendString("--\(boundary)--\r\n")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(challengeToken, forHTTPHeaderField: "X-PoW-Challenge")
        request.setValue(powSolution, forHTTPHeaderField: "X-PoW-Solution")
        request.httpBody = body
        return await executeJSON(request, as: LostFoundCreateResponse.self)
    }

    func resolvePost(postId: String, manageToken: String) async -> LostFoundResult<LostFoundResolveResponse> {
        let escaped = postId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? postId
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/posts/\(escaped)/resolve") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的信息编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(manageToken, forHTTPHeaderField: "X-Manage-Token")
        request.httpBody = Data("{}".utf8)
        return await executeJSON(request, as: LostFoundResolveResponse.self)
    }

    func deletePost(postId: String, manageToken: String) async -> LostFoundResult<Bool> {
        let escaped = postId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? postId
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/posts/\(escaped)") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的信息编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(manageToken, forHTTPHeaderField: "X-Manage-Token")
        do {
            let (data, response) = try await transport(request)
            if (200...299).contains(response.statusCode) {
                return .success(true)
            }
            return .failure(Self.parseFailure(httpStatus: response.statusCode, data: data))
        } catch is URLError {
            return .failure(LostFoundFailure(code: .networkError, message: "无法连接失物招领服务，请检查网络"))
        } catch {
            return .failure(LostFoundFailure(code: .invalidResponse, message: "服务响应异常"))
        }
    }

    func reportPost(
        postId: String,
        reason: LostFoundReportReason,
        note: String,
        challengeToken: String,
        powSolution: String
    ) async -> LostFoundResult<LostFoundReportResult> {
        let escaped = postId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? postId
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/posts/\(escaped)/reports") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的信息编号"))
        }
        let body: Data
        do {
            body = try JSONEncoder().encode(
                LostFoundReportRequestPayload(
                    reasonCode: reason,
                    note: note.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            )
        } catch {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(challengeToken, forHTTPHeaderField: "X-PoW-Challenge")
        request.setValue(powSolution, forHTTPHeaderField: "X-PoW-Solution")
        request.httpBody = body
        return await executeJSON(request, as: LostFoundReportResult.self)
    }

    func fetchMyPostsStatus(
        items: [LostFoundMyPostStatusRequestItem]
    ) async -> LostFoundResult<[LostFoundMyPostStatusItem]> {
        guard !items.isEmpty else { return .success([]) }
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/my-posts/status") else {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "无效的服务地址"))
        }
        let body: Data
        do {
            body = try JSONEncoder().encode(LostFoundMyPostStatusRequestEnvelope(items: Array(items.prefix(20))))
        } catch {
            return .failure(LostFoundFailure(code: .invalidRequest, message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        switch await executeJSON(request, as: LostFoundMyPostStatusResponseEnvelope.self) {
        case .success(let envelope):
            return .success(envelope.items)
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Resolves relative `/api/v1/images/...` paths strictly against normalizedBaseURL.
    func resolveImageUrl(_ relativePath: String) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/api/v1/images/"),
              !trimmed.contains(".."),
              !trimmed.contains("\\"),
              !trimmed.contains("\r"),
              !trimmed.contains("\n"),
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let resolved = URL(string: "\(normalizedBaseURL)\(trimmed)"),
              resolved.scheme?.lowercased() == baseURL.scheme?.lowercased(),
              resolved.host?.lowercased() == baseURL.host?.lowercased(),
              resolved.port == baseURL.port,
              resolved.path.hasPrefix("/api/v1/images/")
        else {
            return nil
        }
        return resolved
    }

    func fetchImageData(relativePath: String, maxBytes: Int) async -> Data? {
        guard let url = resolveImageUrl(relativePath) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        guard let (data, response) = try? await transport(request),
              (200...299).contains(response.statusCode),
              !data.isEmpty,
              data.count <= maxBytes
        else {
            return nil
        }
        return data
    }

    private func executeJSON<T: Decodable & Sendable>(
        _ request: URLRequest,
        as type: T.Type
    ) async -> LostFoundResult<T> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseFailure(httpStatus: response.statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(T.self, from: data)
            return .success(decoded)
        } catch is URLError {
            return .failure(LostFoundFailure(code: .networkError, message: "无法连接失物招领服务，请检查网络"))
        } catch {
            return .failure(LostFoundFailure(code: .invalidResponse, message: "服务响应格式无法识别"))
        }
    }

    private static func parseFailure(httpStatus: Int, data: Data) -> LostFoundFailure {
        let parsed = try? JSONDecoder().decode(LostFoundErrorEnvelope.self, from: data)
        let code = LostFoundErrorCode.fromRaw(parsed?.error?.code)
        let fallbackMessage: String = switch httpStatus {
        case 429: "操作过于频繁，请稍后再试"
        case 503: "服务暂时不可用或处于维护状态"
        case 404: "未找到对应信息"
        case 410: "该信息已超过 7 天并失效"
        case 403: "无权执行该操作"
        default: "请求失败（\(httpStatus)）"
        }
        let detailMessage = parsed?.error?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return LostFoundFailure(
            code: code,
            message: detailMessage.isEmpty ? fallbackMessage : detailMessage,
            retryAfterSeconds: parsed?.retryAfterSeconds ?? 0
        )
    }
}
