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
    let sync: @MainActor () async -> Result<GradesReport, PocketIssue>
    let end: @MainActor () async -> Void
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
            return .success(GradesAttempt(web: web, verify: { landing, cookies in
                let scoped = cookies.compactMap { cookie -> GradesWebCookie? in
                    let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                    guard domain.lowercased() == "app.upc.edu.cn", cookie.path.hasPrefix("/"),
                          cookie.expiresDate.map({ $0 > Date() }) ?? true else { return nil }
                    return GradesWebCookie(name: cookie.name, value: cookie.value, domain: cookie.domain,
                                           path: cookie.path, expiresAtEpochMillis: cookie.expiresDate.map {
                        Int64($0.timeIntervalSince1970 * 1000)
                    } ?? Int64.max)
                }
                do {
                    let verified = try await repo.completeLogin(login: login, landingUrl: landing, cookies: scoped)
                    guard verified.value != nil else { return .failure(PocketIssue(sharedCode: verified.error?.name)) }
                    return .success(())
                } catch { return .failure(.unexpected) }
            }, sync: {
                do {
                    let result = try await repo.syncTerms(login: login)
                    guard let report = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(report)
                } catch { return .failure(.unexpected) }
            }, end: end))
        } catch { return .failure(.unexpected) }
    }
}

@MainActor @Observable
final class GradesModel {
    private let service: any GradesService
    private var generation = 0
    private var activeAttempt: GradesAttempt?
    private var verified: (id: UUID, generation: Int)?
    private(set) var attempt: GradesAttempt?
    private(set) var report: GradesReport?
    private(set) var issue: PocketIssue?
    private(set) var busy = false
    private(set) var filterGeneration = 0

    init(service: (any GradesService)? = nil) { self.service = service ?? GradesKitService() }

    func start() async {
        guard !busy, attempt == nil else { return }
        clear()
        let current = generation
        busy = true
        let result = await service.begin()
        guard current == generation else {
            if case .success(let stale) = result { await stale.end() }
            return
        }
        busy = false
        switch result {
        case .success(let value): activeAttempt = value; attempt = value
        case .failure(let error): issue = error
        }
    }

    func complete(id: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard let activeAttempt, activeAttempt.id == id, attempt?.id == id, !busy else { return }
        let current = generation
        busy = true
        let result = await activeAttempt.verify(landing, cookies)
        guard current == generation, self.activeAttempt?.id == id else { return }
        switch result {
        case .success:
            verified = (id, current)
            attempt = nil // the matching sheet disappearance starts sync
        case .failure(let error):
            issue = error
            attempt = nil
            self.activeAttempt = nil
            busy = false
            await activeAttempt.end()
        }
    }

    func sheetDismissed(id: UUID) async {
        guard let verified, verified.id == id, verified.generation == generation,
              let activeAttempt, activeAttempt.id == id else { return }
        self.verified = nil
        let current = generation
        let result = await activeAttempt.sync()
        guard current == generation, self.activeAttempt?.id == activeAttempt.id else { return }
        self.activeAttempt = nil
        busy = false
        await activeAttempt.end()
        guard current == generation else { return }
        switch result {
        case .success(let value): report = value; filterGeneration += 1
        case .failure(let error): issue = error
        }
    }

    func clear() {
        generation += 1
        let old = activeAttempt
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
