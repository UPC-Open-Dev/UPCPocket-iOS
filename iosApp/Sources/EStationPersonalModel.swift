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

@MainActor private final class StationPersonalHandle {
    let repository: EStationPersonalRepository
    let login: EStationPersonalLogin
    init(repository: EStationPersonalRepository, login: EStationPersonalLogin) {
        self.repository = repository
        self.login = login
    }
}

@MainActor final class StationPersonalKitService: StationPersonalService {
    func begin() async -> Result<StationPersonalLogin, PocketIssue> {
        let repository = UpcPocket.shared.createEStationPersonalRepository()
        do {
            let token = try await repository.beginLogin()
            guard let url = URL(string: token.loginUrl), token.allowsNavigation(url: url.absoluteString) else {
                try? await repository.end(login: token)
                return .failure(.invalidResponse)
            }
            let web = SchoolLogin(url: url, allowsNavigation: { token.allowsNavigation(url: $0) },
                                  isLandingPage: { token.isLandingPage(url: $0) },
                                  complete: { _, _ in .failure(.unexpected) }, cancel: {})
            return .success(StationPersonalLogin(id: UUID(), web: web, handle: StationPersonalHandle(repository: repository, login: token)))
        } catch { return .failure(.unexpected) }
    }
    func complete(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie]) async -> Result<Void, PocketIssue> {
        guard let handle = login.handle as? StationPersonalHandle else { return .failure(.invalidInput) }
        let business = cookies.compactMap { cookie -> EStationWebCookie? in
            guard cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() == "service.upc.edu.cn" else { return nil }
            let expiration = cookie.expiresDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? Int64.max
            return EStationWebCookie(name: cookie.name, value: cookie.value, domain: cookie.domain,
                                     path: cookie.path, expiresAtEpochMillis: expiration)
        }
        do {
            let result = try await handle.repository.completeLogin(login: handle.login, landingUrl: landing, cookies: business)
            return result.value == nil ? .failure(PocketIssue(sharedCode: result.error?.name)) : .success(())
        } catch { return .failure(.unexpected) }
    }
    func saved(_ login: StationPersonalLogin, credential: SchoolAccountCredential, token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> {
        guard let handle = login.handle as? StationPersonalHandle, let gate = token.timetableAuthorization() else { return .failure(.superseded) }
        do {
            let result = try await handle.repository.completeSavedLogin(login: handle.login, username: credential.username, password: credential.password, authorization: gate)
            return result.value == nil ? .failure(PocketIssue(sharedCode: result.error?.name)) : .success(())
        } catch { return .failure(.unexpected) }
    }
    func completeAuthorized(_ login: StationPersonalLogin, landing: String, cookies: [HTTPCookie], token: SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue> {
        guard let handle = login.handle as? StationPersonalHandle, let gate = token.timetableAuthorization() else { return .failure(.superseded) }
        let scoped = cookies.compactMap { cookie -> EStationWebCookie? in
            guard cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() == "service.upc.edu.cn" else { return nil }
            return EStationWebCookie(name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path, expiresAtEpochMillis: cookie.expiresDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? Int64.max)
        }
        do {
            let result = try await handle.repository.completeAuthorizedLogin(login: handle.login, landingUrl: landing, cookies: scoped, authorization: gate)
            return result.value == nil ? .failure(PocketIssue(sharedCode: result.error?.name)) : .success(())
        } catch { return .failure(.unexpected) }
    }
    func cancelRequests(_ login: StationPersonalLogin) { (login.handle as? StationPersonalHandle)?.login.cancelRequests() }
    func page(_ login: StationPersonalLogin, section: StationPersonalSection, number: Int) async -> Result<StationPersonalPage, PocketIssue> {
        guard let handle = login.handle as? StationPersonalHandle, (1...50).contains(number) else { return .failure(.invalidInput) }
        do {
            let result = try await handle.repository.loadPage(login: handle.login, section: section == .pending ? .pending : .applications, page: Int32(number))
            guard let page = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
            return .success(StationPersonalPage(items: page.items.map {
                StationPersonalItem(id: $0.rowKey, title: $0.title, status: $0.status, currentNode: $0.currentNode,
                                    createdAt: $0.createdAt, thirdParty: $0.thirdParty,
                                    progress: $0.progressPercent.map { Int($0.intValue) }, nodes: $0.nodeCount.map { Int($0.intValue) })
            }, page: Int(page.page), total: Int(page.total), hasMore: page.hasMore,
               pageInRange: page.pageInRange, completeForPage: page.completeForPage))
        } catch { return .failure(.unexpected) }
    }
    func end(_ login: StationPersonalLogin) async {
        if let handle = login.handle as? StationPersonalHandle {
            try? await handle.repository.end(login: handle.login)
        }
    }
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
