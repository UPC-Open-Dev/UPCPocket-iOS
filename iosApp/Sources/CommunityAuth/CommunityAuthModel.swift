import Foundation
import Observation

/// Shared singleton session controller for community features (dining reviews and course evaluations).
/// Completely isolated from school CAS credentials and AccountCleanupCoordinator.
@MainActor @Observable
final class CommunityAuthModel {
    private let api: CommunityAuthApiClient
    private let store: any CommunityAuthSessionStorage

    private(set) var user: CommunityUser?
    private(set) var meta = CommunityAuthMeta()
    private(set) var hydrated = false
    private(set) var currentToken: String?

    @ObservationIgnored private var localLoaded = false
    @ObservationIgnored private var metaFetched = false
    @ObservationIgnored private var hydrating = false

    init(
        api: CommunityAuthApiClient? = nil,
        store: any CommunityAuthSessionStorage = KeychainCommunityAuthStore()
    ) {
        if let api {
            self.api = api
        } else {
            self.api = try! CommunityAuthApiClient(baseUrl: communityAuthDefaultBaseURL)
        }
        self.store = store
    }

    /// Reads the saved Keychain session without triggering any network request.
    func loadLocalSessionIfNeeded() {
        guard !localLoaded else { return }
        localLoaded = true
        let saved = store.load()
        currentToken = saved?.token
        user = saved?.user
        hydrated = true
    }

    func hydrate(forceRefreshMeta: Bool = false) async {
        loadLocalSessionIfNeeded()
        guard !hydrating else { return }
        hydrating = true
        defer { hydrating = false }
        if forceRefreshMeta || !metaFetched {
            _ = await refreshMeta()
        }
        if let token = currentToken, !token.isEmpty {
            _ = await refreshMe()
        }
    }

    @discardableResult
    func refreshMeta() async -> CommunityAuthResult<CommunityAuthMeta> {
        let result = await api.fetchMeta()
        if case .success(let fetched) = result {
            metaFetched = true
            meta = fetched
        }
        return result
    }

    @discardableResult
    func refreshMe() async -> CommunityAuthResult<CommunityUser> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CommunityAuthError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        let result = await api.fetchMe(bearerToken: token)
        switch result {
        case .success(let refreshed):
            if let existing = store.load(), existing.token == token {
                store.save(CommunitySavedSession(token: existing.token, expiresAt: existing.expiresAt, user: refreshed))
            }
            user = refreshed
            return .success(refreshed)
        case .failure(let error):
            if error.code == "AUTH_REQUIRED" || error.code == "USER_BANNED" {
                clearSessionLocally()
            }
            return .failure(error)
        }
    }

    func sendVerificationCode(email: String, purpose: CommunityOTPPurpose) async -> CommunityAuthResult<Void> {
        if let emailErr = validateCommunityEmail(email, allowedDomains: meta.allowedEmailDomains) {
            return .failure(CommunityAuthError(code: "VALIDATION_FAILED", message: emailErr))
        }
        let challenge: CommunityChallenge
        switch await api.fetchChallenge() {
        case .success(let value):
            challenge = value
        case .failure(let error):
            return .failure(error)
        }
        let solution: String
        do {
            solution = try await solveCommunityPoW(token: challenge.token, difficulty: challenge.difficulty)
        } catch {
            return .failure(CommunityAuthError(code: "POW_INVALID", message: "安全验证计算失败，请重试"))
        }
        return await api.sendCode(email: email, purpose: purpose, powToken: challenge.token, powSolution: solution)
    }

    func register(
        email: String,
        code: String,
        nickname: String,
        password: String
    ) async -> CommunityAuthResult<CommunityUser> {
        switch await api.register(email: email, code: code, nickname: nickname, password: password) {
        case .success(let response):
            persistSession(response)
            return .success(response.user)
        case .failure(let error):
            return .failure(error)
        }
    }

    func login(email: String, password: String) async -> CommunityAuthResult<CommunityUser> {
        switch await api.login(email: email, password: password) {
        case .success(let response):
            persistSession(response)
            return .success(response.user)
        case .failure(let error):
            return .failure(error)
        }
    }

    func resetPassword(email: String, code: String, newPassword: String) async -> CommunityAuthResult<Void> {
        await api.resetPassword(email: email, code: code, newPassword: newPassword)
    }

    func updateNickname(_ nickname: String) async -> CommunityAuthResult<CommunityUser> {
        if let err = validateCommunityNickname(nickname) {
            return .failure(CommunityAuthError(code: "VALIDATION_FAILED", message: err))
        }
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CommunityAuthError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.updateProfile(bearerToken: token, nickname: nickname) {
        case .success(let updated):
            if let existing = store.load(), existing.token == token {
                store.save(CommunitySavedSession(token: existing.token, expiresAt: existing.expiresAt, user: updated))
            }
            user = updated
            return .success(updated)
        case .failure(let error):
            if error.code == "AUTH_REQUIRED" || error.code == "USER_BANNED" {
                clearSessionLocally()
            }
            return .failure(error)
        }
    }

    func logout() async {
        let token = currentToken
        clearSessionLocally()
        if let token, !token.isEmpty {
            _ = await api.logout(bearerToken: token)
        }
    }

    func deleteAccount(password: String) async -> CommunityAuthResult<Void> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CommunityAuthError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        guard !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(CommunityAuthError(code: "VALIDATION_FAILED", message: "请输入当前密码以确认注销"))
        }
        let result = await api.deleteAccount(bearerToken: token, password: password)
        switch result {
        case .success:
            clearSessionLocally()
            return .success(())
        case .failure(let error):
            if error.code == "AUTH_REQUIRED" || error.code == "USER_BANNED" {
                clearSessionLocally()
            }
            return .failure(error)
        }
    }

    /// Called by downstream community modules when a server reports AUTH_REQUIRED or USER_BANNED.
    func onSessionInvalidated() {
        clearSessionLocally()
    }

    private func persistSession(_ response: CommunityAuthResponse) {
        localLoaded = true
        currentToken = response.token
        store.save(CommunitySavedSession(token: response.token, expiresAt: response.expiresAt, user: response.user))
        user = response.user
        hydrated = true
    }

    private func clearSessionLocally() {
        currentToken = nil
        store.clear()
        user = nil
    }
}
