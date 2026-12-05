import Foundation
import Observation
import UPCPocketKit

struct CardHistoryItem: Identifiable, Equatable {
    let id: String
    let merchant: String
    let time: String
    let category: String
    let amountFen: Int64
    var amount: String {
        let magnitude = amountFen.magnitude
        return "\(amountFen < 0 ? "−" : "+")\(magnitude / 100).\(String(format: "%02llu", magnitude % 100))"
    }
}
struct CardHistoryAttempt {
    let url: URL
    let allows: @MainActor (String, String, Bool) -> Bool
    let isResult: @MainActor (String, String, Bool) -> Bool
    let upgrade: @MainActor (String, String, Bool) -> String?
    let saved: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<[CardHistoryItem], PocketIssue>
    let official: @MainActor (String, SchoolAccountAuthorizationToken) async -> Result<[CardHistoryItem], PocketIssue>
    var canContinueOfficial: @MainActor () -> Bool = { false }
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}
@MainActor protocol CardHistoryService { func begin() async -> Result<CardHistoryAttempt, PocketIssue> }

@MainActor struct CardHistoryKitService: CardHistoryService {
    func begin() async -> Result<CardHistoryAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createCardHistoryRepository()
        do {
            let login = try await repo.beginLogin()
            guard let url = URL(string: login.loginUrl), login.allowsWebNavigation(url: url.absoluteString, method: "GET", isMainFrame: true) else {
                login.cancelRequests(); try? await repo.end(login: login); return .failure(.invalidResponse)
            }
            @MainActor func rows(_ page: CardHistoryPage) -> [CardHistoryItem] {
                page.rows.map { CardHistoryItem(id: $0.id, merchant: $0.title, time: $0.time, category: $0.category, amountFen: $0.amountFen) }
            }
            return .success(CardHistoryAttempt(url: url,
                allows: { login.allowsWebNavigation(url: $0, method: $1, isMainFrame: $2) },
                isResult: { login.isOfficialResult(url: $0, method: $1, isMainFrame: $2) },
                upgrade: { login.upgradeWebNavigation(url: $0, method: $1, isMainFrame: $2) },
                saved: { credential, token in
                    guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                    do {
                        let result = try await repo.loadFirstPage(login: login, username: credential.username, password: credential.password, authorization: gate)
                        guard let page = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                        return .success(rows(page))
                    } catch { return .failure(.unexpected) }
                }, official: { url, token in
                    guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                    do {
                        let result = try await repo.completeOfficialResult(login: login, resultUrl: url, authorization: gate)
                        guard let page = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                        return .success(rows(page))
                    } catch { return .failure(.unexpected) }
                }, canContinueOfficial: { login.canContinueOfficial() }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) }))
        } catch { return .failure(.unexpected) }
    }
}

struct CardHistoryWebAttempt: Identifiable, Equatable { let id: UUID; let generation: UUID }
@MainActor @Observable final class CardHistoryModel {
    private let service: any CardHistoryService
    private var generation = UUID()
    private var token: SchoolAccountAuthorizationToken?
    private weak var account: SchoolAccountModel?
    private var accountRevision: Int?
    private var active: CardHistoryAttempt?
    private(set) var web: CardHistoryWebAttempt?
    private(set) var items: [CardHistoryItem]?
    private(set) var busy = false
    private(set) var issue: PocketIssue?
    var visibleItems: [CardHistoryItem]? { currentAccount ? items : nil }
    var visibleWeb: CardHistoryWebAttempt? { currentAccount ? web : nil }
    private var currentAccount: Bool {
        guard let account, let token, token.isValid(), !account.isChanging,
              account.revision == accountRevision, account.authorizationToken() === token else { return false }
        return true
    }
    init(service: (any CardHistoryService)? = nil) { self.service = service ?? CardHistoryKitService() }

    func sync(account: SchoolAccountModel) async {
        guard !busy else { return }
        clear()
        guard account.hasSavedAccount, let t = account.authorizationToken(), t.isValid() else { issue = .authRequired; return }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let saved = try account.credentialForLogin(), account.revision == revision,
                  account.authorizationToken() === t, t.isValid() else { issue = .superseded; return }
            credential = saved
        } catch { issue = .storage; return }
        self.account = account; accountRevision = revision; token = t; busy = true
        let current = generation
        let result = await service.begin()
        guard current == generation, currentAccount else {
            if case .success(let old) = result { old.cancel(); await old.end() }; return
        }
        switch result {
        case .failure(let error): issue = error; busy = false
        case .success(let attempt):
            active = attempt
            let result = await attempt.saved(credential, t)
            guard current == generation, currentAccount else { return }
            busy = false
            switch result {
            case .success(let rows): items = rows; closeAttempt()
            case .failure(.authRequired):
                if attempt.canContinueOfficial() { web = CardHistoryWebAttempt(id: UUID(), generation: current) }
                else { issue = .authRequired; closeAttempt() }
            case .failure(let error): issue = error; closeAttempt()
            }
        }
    }
    func officialResult(_ url: String, webAttempt: CardHistoryWebAttempt) async {
        guard web == webAttempt, webAttempt.generation == generation, currentAccount, !busy,
              let token, let attempt = active, attempt.isResult(url, "GET", true) else { return }
        web = nil; busy = true
        let current = generation
        let result = await attempt.official(url, token)
        guard current == generation, currentAccount else { return }
        busy = false
        switch result { case .success(let rows): items = rows; case .failure(let error): issue = error }
        closeAttempt()
    }
    func webURL(_ candidate: CardHistoryWebAttempt) -> URL? {
        guard web == candidate, candidate.generation == generation, currentAccount else { return nil }
        return active?.url
    }
    func allows(_ url: String, method: String, main: Bool, attempt: CardHistoryWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, currentAccount else { return false }
        return active?.allows(url, method, main) == true
    }
    func isResult(_ url: String, method: String, main: Bool, attempt: CardHistoryWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, currentAccount else { return false }
        return active?.isResult(url, method, main) == true
    }
    func upgrade(_ url: String, method: String, main: Bool, attempt: CardHistoryWebAttempt) -> URL? {
        guard web == attempt, attempt.generation == generation, currentAccount,
              let value = active?.upgrade(url, method, main) else { return nil }
        return URL(string: value)
    }
    func clear() {
        generation = UUID(); closeAttempt(); token = nil; account = nil; accountRevision = nil
        web = nil; items = nil; busy = false; issue = nil
    }
    private func closeAttempt() { if let attempt = active { active = nil; attempt.cancel(); Task { await attempt.end() } } }
}
