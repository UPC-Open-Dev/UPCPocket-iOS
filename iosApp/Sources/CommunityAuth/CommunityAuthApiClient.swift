import Foundation

typealias CommunityHTTPTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum CommunityAuthApiClientError: Error, Equatable, Sendable {
    case invalidBaseURL
    case insecureBaseURL
}

private final class CommunityNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

private struct CommunitySendCodePayload: Encodable {
    let email: String
    let purpose: CommunityOTPPurpose
}

private struct CommunityRegisterPayload: Encodable {
    let email: String
    let code: String
    let nickname: String
    let password: String
    let deviceLabel: String
}

private struct CommunityLoginPayload: Encodable {
    let email: String
    let password: String
    let deviceLabel: String
}

private struct CommunityResetPasswordPayload: Encodable {
    let email: String
    let code: String
    let newPassword: String
}

private struct CommunityUpdateProfilePayload: Encodable {
    let nickname: String
}

private struct CommunityDeleteAccountPayload: Encodable {
    let password: String
}

private struct CommunityErrorDetail: Decodable {
    let code: String
    let message: String

    private enum CodingKeys: String, CodingKey { case code, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

private struct CommunityErrorEnvelope: Decodable {
    let error: CommunityErrorDetail?
    let retryAfterSeconds: Int

    private enum CodingKeys: String, CodingKey { case error, retryAfterSeconds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        error = try c.decodeIfPresent(CommunityErrorDetail.self, forKey: .error)
        retryAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .retryAfterSeconds) ?? 0
    }
}

/// Stateless HTTPS client for shared community campus-email authentication (dining.upcpocket.cn).
/// Disables redirects, cookies, and caching, and never attaches school CAS credentials.
final class CommunityAuthApiClient: Sendable {
    let normalizedBaseURL: String
    private let transport: CommunityHTTPTransport

    init(
        baseUrl: String = communityAuthDefaultBaseURL,
        allowInsecureForTests: Bool = false,
        transport: CommunityHTTPTransport? = nil
    ) throws {
        let trimmed = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host,
              !host.isEmpty
        else {
            throw CommunityAuthApiClientError.invalidBaseURL
        }
        guard scheme == "https" || (allowInsecureForTests && scheme == "http") else {
            throw CommunityAuthApiClientError.insecureBaseURL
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
        return URLSession(configuration: config, delegate: CommunityNoRedirectDelegate(), delegateQueue: nil)
    }()

    static func makeDefaultTransport() -> CommunityHTTPTransport {
        let session = sharedSession
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (data, http)
        }
    }

    func fetchMeta() async -> CommunityAuthResult<CommunityAuthMeta> {
        guard let request = makeRequest(path: "/api/v1/meta", method: "GET") else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        return await executeJSON(request, as: CommunityAuthMeta.self)
    }

    func fetchChallenge() async -> CommunityAuthResult<CommunityChallenge> {
        guard let request = makeRequest(path: "/api/v1/challenge", method: "GET") else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        return await executeJSON(request, as: CommunityChallenge.self)
    }

    func sendCode(
        email: String,
        purpose: CommunityOTPPurpose,
        powToken: String,
        powSolution: String
    ) async -> CommunityAuthResult<Void> {
        guard var request = makeJSONRequest(
            path: "/api/v1/auth/send-code",
            method: "POST",
            payload: CommunitySendCodePayload(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                purpose: purpose
            )
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        request.setValue(powToken, forHTTPHeaderField: "X-PoW-Token")
        request.setValue(powSolution, forHTTPHeaderField: "X-PoW-Solution")
        return await executeUnit(request)
    }

    func register(
        email: String,
        code: String,
        nickname: String,
        password: String,
        deviceLabel: String = "iOS"
    ) async -> CommunityAuthResult<CommunityAuthResponse> {
        guard let request = makeJSONRequest(
            path: "/api/v1/auth/register",
            method: "POST",
            payload: CommunityRegisterPayload(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                deviceLabel: deviceLabel
            )
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        return await executeJSON(request, as: CommunityAuthResponse.self)
    }

    func login(
        email: String,
        password: String,
        deviceLabel: String = "iOS"
    ) async -> CommunityAuthResult<CommunityAuthResponse> {
        guard let request = makeJSONRequest(
            path: "/api/v1/auth/login",
            method: "POST",
            payload: CommunityLoginPayload(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                deviceLabel: deviceLabel
            )
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        return await executeJSON(request, as: CommunityAuthResponse.self)
    }

    func resetPassword(
        email: String,
        code: String,
        newPassword: String
    ) async -> CommunityAuthResult<Void> {
        guard let request = makeJSONRequest(
            path: "/api/v1/auth/reset-password",
            method: "POST",
            payload: CommunityResetPasswordPayload(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                code: code.trimmingCharacters(in: .whitespacesAndNewlines),
                newPassword: newPassword
            )
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        return await executeUnit(request)
    }

    func logout(bearerToken: String) async -> CommunityAuthResult<Void> {
        guard var request = makeRequest(path: "/api/v1/auth/logout", method: "POST") else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        attachBearer(bearerToken, to: &request)
        return await executeUnit(request)
    }

    func fetchMe(bearerToken: String) async -> CommunityAuthResult<CommunityUser> {
        guard var request = makeRequest(path: "/api/v1/auth/me", method: "GET") else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "无效的服务地址"))
        }
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: CommunityUser.self)
    }

    func updateProfile(bearerToken: String, nickname: String) async -> CommunityAuthResult<CommunityUser> {
        guard var request = makeJSONRequest(
            path: "/api/v1/auth/profile",
            method: "PATCH",
            payload: CommunityUpdateProfilePayload(
                nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        attachBearer(bearerToken, to: &request)
        return await executeJSON(request, as: CommunityUser.self)
    }

    func deleteAccount(bearerToken: String, password: String) async -> CommunityAuthResult<Void> {
        guard var request = makeJSONRequest(
            path: "/api/v1/auth/me",
            method: "DELETE",
            payload: CommunityDeleteAccountPayload(password: password)
        ) else {
            return .failure(CommunityAuthError(code: "INVALID_REQUEST", message: "请求编码失败"))
        }
        attachBearer(bearerToken, to: &request)
        return await executeUnit(request)
    }

    private func makeRequest(path: String, method: String) -> URLRequest? {
        guard let url = URL(string: "\(normalizedBaseURL)\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        return request
    }

    private func makeJSONRequest<P: Encodable>(path: String, method: String, payload: P) -> URLRequest? {
        guard var request = makeRequest(path: path, method: method),
              let data = try? JSONEncoder().encode(payload)
        else { return nil }
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        return request
    }

    private func attachBearer(_ token: String, to request: inout URLRequest) {
        if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func executeJSON<T: Decodable & Sendable>(
        _ request: URLRequest,
        as type: T.Type
    ) async -> CommunityAuthResult<T> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            let decoded = try JSONDecoder().decode(T.self, from: data)
            return .success(decoded)
        } catch is URLError {
            return .failure(CommunityAuthError(code: "NETWORK_ERROR", message: communityAuthErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(CommunityAuthError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private func executeUnit(_ request: URLRequest) async -> CommunityAuthResult<Void> {
        do {
            let (data, response) = try await transport(request)
            guard (200...299).contains(response.statusCode) else {
                return .failure(Self.parseError(httpStatus: response.statusCode, data: data))
            }
            return .success(())
        } catch is URLError {
            return .failure(CommunityAuthError(code: "NETWORK_ERROR", message: communityAuthErrorMessage(code: "NETWORK_ERROR")))
        } catch {
            return .failure(CommunityAuthError(code: "INVALID_RESPONSE", message: "服务返回异常"))
        }
    }

    private static func parseError(httpStatus: Int, data: Data) -> CommunityAuthError {
        let envelope = try? JSONDecoder().decode(CommunityErrorEnvelope.self, from: data)
        let rawCode = envelope?.error?.code.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = rawCode.isEmpty ? "HTTP_\(httpStatus)" : rawCode
        let message = communityAuthErrorMessage(code: code, fallback: envelope?.error?.message ?? "")
        return CommunityAuthError(
            code: code,
            message: message,
            retryAfterSeconds: envelope?.retryAfterSeconds ?? 0,
            httpStatus: httpStatus
        )
    }
}
