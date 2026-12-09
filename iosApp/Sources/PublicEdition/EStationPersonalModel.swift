import Foundation
import Observation
import UPCPocketKit

struct StationPersonalItem: Identifiable {
    let id: Int32
    let title: String
    let status: String?
    let currentNode: String?
    let createdAt: String?
    let thirdParty: Bool
    let progress: Int?
    let nodes: Int?
}
struct StationPersonalPage {
    let items: [StationPersonalItem]
    let page: Int
    let total: Int
    let hasMore: Bool
    let pageInRange: Bool
    let completeForPage: Bool
}
enum StationPersonalSection: String, CaseIterable {
    case pending, applications
    var title: String { self == .pending ? "待处理" : "在办" }
}
struct StationPersonalLogin: Identifiable {
    let id: UUID
    let web: SchoolLogin
    let handle: AnyObject
}
@MainActor protocol StationPersonalService {
    func begin() async -> Result<StationPersonalLogin, PocketIssue>
    func complete(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie]) async -> Result<Void, PocketIssue>
    func page(_ login: StationPersonalLogin, section: StationPersonalSection, number: Int) async -> Result<StationPersonalPage, PocketIssue>
    func end(_ login: StationPersonalLogin) async
    func saved(_ login: StationPersonalLogin, credential: SchoolAccountCredential, token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>
    func completeAuthorized(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie], token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>
    func cancelRequests(_ login: StationPersonalLogin)
}
extension StationPersonalService {
    func saved(_ login: StationPersonalLogin, credential: SchoolAccountCredential, token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> { .failure(.authRequired) }
    func completeAuthorized(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie], token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> { await complete(login, landing: landing, cookies: cookies) }
    func cancelRequests(_ login: StationPersonalLogin) { }
}

@MainActor final class StationPersonalKitService: StationPersonalService {
    func begin() async -> Result<StationPersonalLogin, PocketIssue> { .failure(.closedSource) }

    func complete(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie]) async -> Result<Void, PocketIssue> {
        .failure(.closedSource)
    }

    func page(_ login: StationPersonalLogin, section: StationPersonalSection, number: Int) async -> Result<StationPersonalPage, PocketIssue> {
        .failure(.closedSource)
    }

    func saved(_ login: StationPersonalLogin, credential: SchoolAccountCredential, token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> {
        .failure(.closedSource)
    }

    func end(_ login: StationPersonalLogin) {}
}

@MainActor @Observable final class EStationPersonalModel {
    enum Phase { case signedOut, opening, awaiting, verifying, authorized }
    private let service: any StationPersonalService
    private let account: SchoolAccountModel
    private var generation = UUID()
    private var readID = UUID()
    private var readingGeneration: UUID?
    private var accountRevision: Int?
    private var accountToken: SchoolAccountAuthorizationToken?
    private var issueToken: SchoolAccountAuthorizationToken?
    private var issueRevision: Int?
    private var login: StationPersonalLogin?
    private(set) var phase: Phase = .signedOut
    private var page: StationPersonalPage?
    private(set) var requestedPage = 1
    private(set) var section: StationPersonalSection = .pending
    private(set) var loading = false
    private(set) var issue: PocketIssue?
    var webLogin: SchoolLogin? { canPresent && (phase == .awaiting || phase == .verifying) ? login?.web : nil }
    var presentedPage: StationPersonalPage? { canPresent && phase == .authorized ? page : nil }
    var presentedIssue: PocketIssue? {
        if phase == .signedOut { return canUseAccount && issueRevision == account.revision && issueToken?.isValid() == true ? issue : nil }
        return canPresent ? issue : nil
    }
    var canUseAccount: Bool { !account.isChanging && account.status != .loading && account.status != .unavailable && account.status != .corrupted }
    var canPresent: Bool { canUseAccount && accountRevision == account.revision && accountToken?.isValid() == true }
    init(account: SchoolAccountModel, service: (any StationPersonalService)? = nil) {
        self.account = account
        self.service = service ?? StationPersonalKitService()
    }
    private func current(_ id: UUID) -> Bool { generation == id && canPresent }
    func begin() async {
        guard canUseAccount, phase == .signedOut, let token = account.authorizationToken(), token.isValid() else { return }
        accountToken = token
        issueToken = nil
        accountRevision = account.revision
        let id = UUID(); generation = id
        issue = nil; issueRevision = nil; phase = .opening
        let result = await service.begin()
        guard current(id), phase == .opening else {
            if case .success(let stale) = result { await service.end(stale) }
            return
        }
        switch result {
        case .success(let attempt):
            login = attempt
            guard account.hasSavedAccount else { phase = .awaiting; return }
            guard let credential = try? account.credentialForLogin(), token.isValid() else { phase = .awaiting; return }
            phase = .verifying
            let saved = await service.saved(attempt, credential: credential, token: token)
            guard current(id), phase == .verifying else { return }
            switch saved {
            case .success: phase = .authorized; await load(section, page: 1)
            case .failure(.authRequired): phase = .awaiting
            case .failure(let error): invalidate(issue: error)
            }
        case .failure(let error): phase = .signedOut; issue = error; issueRevision = account.revision; issueToken = accountToken; accountToken = nil
        }
    }
    func complete(webID: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard let login, login.web.id == webID, phase == .awaiting, canPresent, login.web.isLandingPage(landing) else { return }
        let id = generation
        phase = .verifying
        guard let token = accountToken else { invalidate(); return }
        let result = await service.completeAuthorized(login, landing: landing, cookies: cookies, token: token)
        guard current(id), phase == .verifying else { return }
        switch result {
        case .success: phase = .authorized; await load(section, page: 1)
        case .failure(let error): invalidate(issue: error)
        }
    }
    func load(_ section: StationPersonalSection, page number: Int) async {
        guard let login, phase == .authorized, canPresent, (1...50).contains(number) else { return }
        let id = generation
        self.section = section
        requestedPage = number
        readID = UUID()
        page = nil
        issue = nil
        loading = true
        // KMP permits only one active read per attempt. Keep only the latest request.
        guard readingGeneration != id else { return }
        readingGeneration = id
        defer { if readingGeneration == id { readingGeneration = nil } }
        while current(id), phase == .authorized {
            let request = readID, targetSection = self.section, targetPage = requestedPage
            let result = await service.page(login, section: targetSection, number: targetPage)
            guard current(id), phase == .authorized else { return }
            if case .failure(let error) = result, error == .authRequired || error == .superseded {
                invalidate(issue: error)
                return
            }
            if readID != request { continue }
            loading = false
            switch result {
            case .success(let value): page = value
            case .failure(let error): issue = error
            }
            return
        }
    }
    func cancel(webID: UUID) {
        guard let login, login.web.id == webID, phase == .awaiting || phase == .verifying else { return }
        invalidate()
    }
    func webFailed(webID: UUID, issue: PocketIssue) {
        guard let login, login.web.id == webID, phase == .awaiting || phase == .verifying, canPresent else { return }
        invalidate(issue: issue)
    }
    func selectSection(_ target: StationPersonalSection) {
        section = target
    }

    func invalidate(issue: PocketIssue? = nil) {
        generation = UUID(); readID = UUID(); readingGeneration = nil
        let old = login
        issueToken = issue == nil ? nil : accountToken
        accountToken = nil
        login = nil; page = nil; loading = false; phase = .signedOut; accountRevision = nil
        self.issue = issue
        issueRevision = issue == nil ? nil : account.revision
        if let old { service.cancelRequests(old); Task { await service.end(old) } }
    }
    func accountChanged() { if !canPresent && (phase != .signedOut || login != nil) { invalidate() } }
}
