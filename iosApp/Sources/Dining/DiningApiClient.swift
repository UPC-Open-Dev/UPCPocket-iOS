import Foundation

typealias DiningHTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum DiningApiClientError: Error, Equatable, Sendable {
    case invalidBaseURL
    case insecureBaseURL
}

private final class DiningNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

private struct DiningReviewPayload: Encodable {
    let tasteScore: Int
    let valueScore: Int
    let speedScore: Int
    let content: String
    let spentYuan: Double?
    let recommendedDish: String
    let keepImageIds: [String]
}

private struct DiningReportPayload: Encodable {
    let reasonCode: DiningReportReason
    let note: String
}

private struct DiningErrorDetail: Decodable {
    let code: String
    let message: String

    private enum CodingKeys: String, CodingKey { case code, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

private struct DiningErrorEnvelope: Decodable {
    let error: DiningErrorDetail?
    let retryAfterSeconds: Int

    private enum CodingKeys: String, CodingKey { case error, retryAfterSeconds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = try c.decodeIfPresent(DiningErrorDetail.self, forKey: .error)
        retryAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .retryAfterSeconds) ?? 0
    }
}

/// Stateless HTTPS client for the standalone Go dining backend (https://dining.upcpocket.cn).
/// Disables redirects, cookies, and caching, and never attaches school CAS credentials.
final class DiningApiClient: Sendable {
    let normalizedBaseURL: String
    private let baseURL: URL
    private let transport: DiningHTTPTransport

    init(
        baseUrl: String = diningDefaultBaseURL,
        allowInsecureForTests: Bool = false,
        transport: DiningHTTPTransport? = nil
    ) throws {
        let trimmed = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host,
              !host.isEmpty
        else {
            throw DiningApiClientError.invalidBaseURL
        }
        guard scheme == "https" || (allowInsecureForTests && scheme == "http") else {
            throw DiningApiClientError.insecureBaseURL
        }
        normalizedBaseURL = trimmed
        baseURL = parsed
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
        return URLSession(configuration: config, delegate: DiningNoRedirectDelegate(), delegateQueue: nil)
    }()

    static func makeDefaultTransport() -> DiningHTTPTransport {
        let session = sharedSession
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        }
    }

    /// Resolves only safe relative media paths under `/api/v1/catalog/photos/` or `/api/v1/review-images/`.
    func resolveMediaUrl(_ relativePath: String) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowedPrefixes = ["/api/v1/catalog/photos/", "/api/v1/review-images/"]
        guard allowedPrefixes.contains(where: { trimmed.hasPrefix($0) }),
              !trimmed.contains(".."),
              !trimmed.contains("\\"),
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let resolved = URL(string: "\(normalizedBaseURL)\(trimmed)"),
              resolved.scheme?.lowercased() == baseURL.scheme?.lowercased(),
              resolved.host?.lowercased() == baseURL.host?.lowercased(),
              resolved.port == baseURL.port,
              allowedPrefixes.contains(where: { resolved.path.hasPrefix($0) })
        else {
            return nil
        }
        return resolved
    }

    func fetchMeta() async -> DiningResult<DiningMeta> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/meta") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: DiningMeta.self)
    }

    func fetchCatalog(ifNoneMatch: String? = nil) async -> DiningCatalogResult {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/catalog") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的服务地址"))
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
            let snapshot = try JSONDecoder().decode(DiningCatalogSnapshot.self, from: data)
            let etag = response.value(forHTTPHeaderField: "ETag") ?? ""
            return .updated(snapshot: snapshot, etag: etag)
        } catch is URLError {
            return .failure(DiningError(code: "NETWORK_ERROR", message: diningErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(DiningError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    func fetchStallDetail(stallId: String) async -> DiningResult<DiningStallDetail> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/stalls/\(escapeSegment(stallId))") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的档口编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return await executeJSON(request, as: DiningStallDetail.self)
    }

    func listStallReviews(
        stallId: String,
        sort: DiningReviewSort = .latest,
        cursor: String = "",
        limit: Int = 20,
        bearerToken: String? = nil
    ) async -> DiningResult<DiningReviewPage> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/stalls/\(escapeSegment(stallId))/reviews") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的档口编号"))
        }
        var queryItems = [
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 30))),
        ]
        let trimmedCursor = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCursor.isEmpty {
            queryItems.append(URLQueryItem(name: "cursor", value: trimmedCursor))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: DiningReviewPage.self)
    }

    func createReview(
        bearerToken: String,
        stallId: String,
        draft: DiningReviewDraft,
        spentYuan: Double?,
        images: [CompressedUploadImage]
    ) async -> DiningResult<DiningReviewWriteResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/stalls/\(escapeSegment(stallId))/reviews") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的档口编号"))
        }
        guard let (boundary, body) = buildReviewMultipart(draft: draft, spentYuan: spentYuan, images: images) else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "表单编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: DiningReviewWriteResponse.self)
    }

    func updateReview(
        bearerToken: String,
        reviewId: String,
        draft: DiningReviewDraft,
        spentYuan: Double?,
        images: [CompressedUploadImage]
    ) async -> DiningResult<DiningReviewWriteResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的评价编号"))
        }
        guard let (boundary, body) = buildReviewMultipart(draft: draft, spentYuan: spentYuan, images: images) else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "表单编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: DiningReviewWriteResponse.self)
    }

    func deleteReview(bearerToken: String, reviewId: String) async -> DiningResult<DiningDeleteResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的评价编号"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: DiningDeleteResponse.self)
    }

    func listMyReviews(bearerToken: String, cursor: String = "") async -> DiningResult<DiningReviewPage> {
        guard var components = URLComponents(string: "\(normalizedBaseURL)/api/v1/me/reviews") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var items = [URLQueryItem(name: "limit", value: "20")]
        let trimmed = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "cursor", value: trimmed)) }
        components.queryItems = items
        guard let url = components.url else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的查询参数"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: DiningReviewPage.self)
    }

    /// Matches Go backend: POST {} to like, DELETE to unlike.
    func setReviewLike(bearerToken: String, reviewId: String, like: Bool) async -> DiningResult<DiningLikeResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))/like") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的评价编号"))
        }
        var request = URLRequest(url: url)
        if like {
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        } else {
            request.httpMethod = "DELETE"
        }
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: DiningLikeResponse.self)
    }

    func listFavorites(bearerToken: String) async -> DiningResult<DiningFavoritesResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/me/favorites") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: DiningFavoritesResponse.self)
    }

    func setFavorite(bearerToken: String, stallId: String, favorite: Bool) async -> DiningResult<Void> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/me/favorites/\(escapeSegment(stallId))") else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "无效的档口编号"))
        }
        var request = URLRequest(url: url)
        if favorite {
            request.httpMethod = "PUT"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        } else {
            request.httpMethod = "DELETE"
        }
        attachBearer(bearerToken, to: &request)
        return await executeUnit(request)
    }

    func reportReview(
        bearerToken: String,
        reviewId: String,
        reason: DiningReportReason,
        note: String = ""
    ) async -> DiningResult<DiningReportResponse> {
        guard let url = URL(string: "\(normalizedBaseURL)/api/v1/reviews/\(escapeSegment(reviewId))/reports"),
              let body = try? JSONEncoder().encode(
                  DiningReportPayload(reasonCode: reason, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
              )
        else {
            return .failure(DiningError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachBearer(bearerToken, to: &request)
        request.httpBody = body
        return await executeJSON(request, as: DiningReportResponse.self)
    }

    func fetchImageData(relativePath: String, maxBytes: Int = 8 * 1024 * 1024) async -> Data? {
        guard let url = resolveMediaUrl(relativePath) else { return nil }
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

    private func buildReviewMultipart(
        draft: DiningReviewDraft,
        spentYuan: Double?,
        images: [CompressedUploadImage]
    ) -> (boundary: String, body: Data)? {
        let payload = DiningReviewPayload(
            tasteScore: draft.tasteScore,
            valueScore: draft.valueScore,
            speedScore: draft.speedScore,
            content: draft.content.trimmingCharacters(in: .whitespacesAndNewlines),
            spentYuan: spentYuan,
            recommendedDish: draft.recommendedDish.trimmingCharacters(in: .whitespacesAndNewlines),
            keepImageIds: draft.keepImageIds
        )
        guard let payloadData = try? JSONEncoder().encode(payload) else { return nil }
        let boundary = "UPCPocketDining-\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"payload\"\r\n")
        append("Content-Type: application/json; charset=utf-8\r\n\r\n")
        body.append(payloadData)
        append("\r\n")

        for (index, img) in images.enumerated() {
            let safeName = (img.fileName.isEmpty ? "dish_\(index + 1).jpg" : img.fileName)
                .replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"images\"; filename=\"\(safeName)\"\r\n")
            append("Content-Type: \(img.mimeType)\r\n\r\n")
            body.append(img.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")
        return (boundary, body)
    }

    private func escapeSegment(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    private func attachBearer(_ token: String?, to request: inout URLRequest) {
        if let token, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func executeJSON<T: Decodable & Sendable>(
        _ request: URLRequest,
        as type: T.Type
    ) async -> DiningResult<T> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(T.self, from: data)
            return .success(decoded)
        } catch is URLError {
            return .failure(DiningError(code: "NETWORK_ERROR", message: diningErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(DiningError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private func executeUnit(_ request: URLRequest) async -> DiningResult<Void> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            return .success(())
        } catch is URLError {
            return .failure(DiningError(code: "NETWORK_ERROR", message: diningErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(DiningError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private static func parseError(httpStatus: Int, data: Data) -> DiningError {
        let env = try? JSONDecoder().decode(DiningErrorEnvelope.self, from: data)
        let rawCode = env?.error?.code.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = rawCode.isEmpty ? "HTTP_\(httpStatus)" : rawCode
        let message = diningErrorMessage(code: code, fallback: env?.error?.message ?? "")
        return DiningError(
            code: code,
            message: message,
            retryAfterSeconds: env?.retryAfterSeconds ?? 0,
            httpStatus: httpStatus
        )
    }
}
