import Foundation
import Observation
import UPCPocketKit

@MainActor
protocol GradesService {
    func begin() async -> Result<GradesAttempt, PocketIssue>
}

struct GradesAttempt: Identifiable {
    let id = UUID()
    let web: SchoolLogin
    let verify: @MainActor (String, [HTTPCookie]) async -> Result<Void, PocketIssue>
    let sync: @MainActor (@escaping @Sendable () -> Bool) async -> Result<GradesReport, PocketIssue>
    let end: @MainActor () async -> Void
    var saved: (@MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>)? = nil
    var verifyAuthorized: (@MainActor (String, [HTTPCookie], SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>)? = nil
    var cancelRequests: @MainActor () -> Void = {}
}

@MainActor
struct GradesKitService: GradesService {
    func begin() async -> Result<GradesAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createGradesRepository()
        do {
            let login = try await repo.beginLogin()
            guard let url = URL(string: login.loginUrl), login.allowsNavigation(url: url.absoluteString) else {
                try? await repo.end(login: login)
                return .failure(.invalidResponse)
            }
            let end: @MainActor () async -> Void = { try? await repo.end(login: login) }
            let web = SchoolLogin(url: url, allowsNavigation: { login.allowsNavigation(url: $0) },
                                  isLandingPage: { login.isLandingPage(url: $0) },
                                  complete: { _, _ in .failure(.unexpected) }, cancel: end)
            func scopedCookies(_ cookies: [HTTPCookie]) -> [GradesWebCookie] {
                cookies.compactMap { cookie -> GradesWebCookie? in
                    let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                    guard domain.lowercased() == "app.upc.edu.cn", cookie.path.hasPrefix("/"),
                          cookie.expiresDate.map({ $0 > Date() }) ?? true else { return nil }
                    return GradesWebCookie(name: cookie.name, value: cookie.value, domain: cookie.domain,
                                           path: cookie.path, expiresAtEpochMillis: cookie.expiresDate.map {
                        Int64($0.timeIntervalSince1970 * 1000)
                    } ?? Int64.max)
                }
            }
            return .success(GradesAttempt(web: web, verify: { landing, cookies in
                let scoped = scopedCookies(cookies)
                do {
                    let verified = try await repo.completeLogin(login: login, landingUrl: landing, cookies: scoped)
                    guard verified.value != nil else { return .failure(PocketIssue(sharedCode: verified.error?.name)) }
                    return .success(())
                } catch { return .failure(.unexpected) }
            }, sync: { isCurrent in
                do {
                    let result = try await repo.syncTermsWhileCurrent(
                        login: login, isCurrent: { KotlinBoolean(bool: isCurrent()) }
                    )
                    guard let report = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(report)
                } catch { return .failure(.unexpected) }
            }, end: end, saved: { credential, token in
                guard let authorization = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeSavedLogin(login: login, username: credential.username,
                                                                   password: credential.password, authorization: authorization)
                    guard result.value != nil else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(())
                } catch { return .failure(.unexpected) }
            }, verifyAuthorized: { landing, cookies, token in
                guard let authorization = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeAuthorizedLogin(login: login, landingUrl: landing,
                                                                        cookies: scopedCookies(cookies), authorization: authorization)
                    guard result.value != nil else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(())
                } catch { return .failure(.unexpected) }
            }, cancelRequests: { login.cancelRequests() }))
        } catch { return .failure(.unexpected) }
    }
}

@MainActor @Observable
final class GradesModel {
    private let service: any GradesService
    private var generation = 0
    private var accountRevision: Int?
    private var accountState: (@MainActor () -> (revision: Int, changing: Bool))?
    private var tokenProvider: (@MainActor () -> SchoolAccountAuthorizationToken?)?
    private var credentialProvider: (@MainActor () throws -> SchoolAccountCredential?)?
    private var accountToken: SchoolAccountAuthorizationToken?
    private var attemptToken: SchoolAccountAuthorizationToken?
    private var activeAttempt: GradesAttempt?
    private var verified: (id: UUID, generation: Int)?
    private(set) var attempt: GradesAttempt?
    private(set) var report: GradesReport?
    private(set) var issue: PocketIssue?
    private(set) var busy = false
    private(set) var filterGeneration = 0

    // Presentation reads must not mutate state or end an attempt during View.body.
    private var accountAllowsPresentation: Bool {
        guard let accountState else { return true }
        let state = accountState()
        return !state.changing && state.revision == accountRevision && (accountToken?.isValid() ?? true)
    }

    var presentedAttempt: GradesAttempt? { accountAllowsPresentation ? attempt : nil }
    var presentedReport: GradesReport? { accountAllowsPresentation ? report : nil }

    init(service: (any GradesService)? = nil) { self.service = service ?? GradesKitService() }

    func bindAccountState(
        _ state: @escaping @MainActor () -> (revision: Int, changing: Bool),
        token: (@MainActor () -> SchoolAccountAuthorizationToken?)? = nil,
        credential: (@MainActor () throws -> SchoolAccountCredential?)? = nil
    ) {
        accountState = state
        tokenProvider = token
        credentialProvider = credential
        let current = state()
        observeAccountRevision(current.revision)
        if current.changing { clear() }
    }

    private func accountIsCurrent() -> Bool {
        guard accountAllowsPresentation else {
            clear()
            return false
        }
        return true
    }

    func observeAccountRevision(_ revision: Int) {
        if let previous = accountRevision, previous != revision { clear() }
        accountRevision = revision
    }

    func start() async {
        guard accountIsCurrent(), !busy, attempt == nil else { return }
        clear()
        guard let token = tokenProvider?() ?? (tokenProvider == nil ? SchoolAccountAuthorizationToken() : nil),
              token.isValid() else { return }
        accountToken = token
        attemptToken = SchoolAccountAuthorizationToken()
        let current = generation
        busy = true
        let credential: SchoolAccountCredential?
        do { credential = try credentialProvider?() }
        catch {
            guard current == generation, accountIsCurrent(), token.isValid() else { clear(); return }
            credential = nil
        }
        guard current == generation, accountIsCurrent(), token.isValid() else { clear(); return }
        let result = await service.begin()
        guard current == generation, accountIsCurrent() else {
            if case .success(let stale) = result { stale.cancelRequests(); await stale.end() }
            return
        }
        switch result {
        case .success(let value):
            activeAttempt = value
            if let credential, let saved = value.saved {
                let outcome = await saved(credential, token)
                guard current == generation, accountIsCurrent(), self.activeAttempt?.id == value.id, token.isValid() else { return }
                switch outcome {
                case .success:
                    verified = (value.id, current)
                    await sheetDismissed(id: value.id)
                case .failure(.authRequired): busy = false; attempt = value
                case .failure(let error):
                    issue = error; busy = false; self.activeAttempt = nil
                    value.cancelRequests(); await value.end()
                }
            } else { busy = false; attempt = value }
        case .failure(let error): busy = false; issue = error
        }
    }

    func complete(id: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard accountIsCurrent(), let activeAttempt, activeAttempt.id == id, attempt?.id == id, !busy else { return }
        let current = generation
        busy = true
        let result: Result<Void, PocketIssue>
        if let token = accountToken, let verifyAuthorized = activeAttempt.verifyAuthorized {
            result = await verifyAuthorized(landing, cookies, token)
        } else { result = await activeAttempt.verify(landing, cookies) }
        guard current == generation, accountIsCurrent(), self.activeAttempt?.id == id else { return }
        switch result {
        case .success:
            verified = (id, current)
            attempt = nil // the matching sheet disappearance starts sync
        case .failure(let error):
            issue = error
            attempt = nil
            self.activeAttempt = nil
            busy = false
            activeAttempt.cancelRequests(); await activeAttempt.end()
        }
    }

    func sheetDismissed(id: UUID) async {
        guard accountIsCurrent(), let verified, verified.id == id, verified.generation == generation,
              let activeAttempt, activeAttempt.id == id,
              let accountToken, let attemptToken else { return }
        guard accountToken.isValid(), attemptToken.isValid() else { clear(); return }
        self.verified = nil
        let current = generation
        let result = await activeAttempt.sync { accountToken.isValid() && attemptToken.isValid() }
        guard current == generation, accountIsCurrent(), self.activeAttempt?.id == activeAttempt.id else { return }
        self.activeAttempt = nil
        busy = false
        await activeAttempt.end()
        guard current == generation, accountIsCurrent() else { return }
        switch result {
        case .success(let value): report = value; filterGeneration += 1
        case .failure(let error): issue = error
        }
    }

    func clear() {
        generation += 1
        attemptToken?.invalidate()
        attemptToken = nil
        accountToken = nil
        let old = activeAttempt
        old?.cancelRequests()
        activeAttempt = nil
        attempt = nil
        verified = nil
        report = nil
        issue = nil
        busy = false
        filterGeneration += 1
        if let old { Task { await old.end() } }
    }
}
