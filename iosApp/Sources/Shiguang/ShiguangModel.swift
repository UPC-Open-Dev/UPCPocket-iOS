import Foundation
import Observation
import UPCPocketKit

struct ActivityField: Identifiable, Equatable {
    let label: String
    let value: String
    var id: String { label }

    static func visible(_ values: [String: String], detail: Bool) -> [ActivityField] {
        let labels = detail
            ? ["活动时间", "活动地点", "报名时间", "学时", "学分", "活动分类", "活动标签", "组织形式", "培养目标", "能力指标", "归属组织", "活动院系", "活动年级"]
            : ["活动时间", "地点", "报名时间", "报名截止时间", "学时", "学分", "分类"]
        return labels.compactMap { label in
            guard let value = values[label]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return ActivityField(label: label, value: value)
        }
    }
}
struct ActivityRow: Identifiable, Equatable { let id: String; let title: String; var fields: [ActivityField] = [] }
struct ActivityPage { let rows: [ActivityRow]; let next: Int? }
struct ActivityDetail { let title: String; let text: String; var fields: [ActivityField] = [] }
struct ActivityAttempt {
    let authenticate: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<ActivityPage, PocketIssue>
    let callback: @MainActor (String, SchoolAccountAuthorizationToken) async -> Result<ActivityPage, PocketIssue>
    let page: @MainActor (Int, String) async -> Result<ActivityPage, PocketIssue>
    let detail: @MainActor (String) async -> Result<ActivityDetail, PocketIssue>
    var canContinueOfficial: @MainActor () -> Bool = { false }
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
    var webURL: URL = ShiguangWebPolicy.entry
    var allowsWeb: @MainActor (String) -> Bool = { URL(string: $0).map(ShiguangWebPolicy.allowsCAS) ?? false }
    var isWebCallback: @MainActor (String) -> Bool = { URL(string: $0).map { ShiguangWebPolicy.callback($0, method: "GET", mainFrame: true) } ?? false }
}
@MainActor protocol ActivityService { func begin() async -> Result<ActivityAttempt, PocketIssue> }

@MainActor struct ActivityKitService: ActivityService {
    func begin() async -> Result<ActivityAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createShiguangActivitiesRepository()
        do {
            let login = try await repo.beginLogin()
            var refs: [String: ShiguangActivity] = [:]
            @MainActor func map(_ value: ShiguangActivityPage) -> ActivityPage {
                refs.removeAll()
                let rows = value.items.map { item in
                    let key = "\(item.kind.name):\(item.id)"
                    refs[key] = item
                    return ActivityRow(id: key, title: item.title, fields: ActivityField.visible(item.fields, detail: false))
                }
                return ActivityPage(rows: rows, next: value.nextPage.map { Int($0.intValue) })
            }
            return .success(ActivityAttempt(authenticate: { credential, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeSavedLogin(login: login, username: credential.username, password: credential.password, authorization: gate)
                    guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(map(value))
                } catch { return .failure(.unexpected) }
            }, callback: { raw, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeWebCallback(login: login, rawCallback: raw, authorization: gate)
                    guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(map(value))
                } catch { return .failure(.unexpected) }
            }, page: { page, keyword in
                do {
                    let result = try await repo.page(login: login, page: Int32(page), keyword: keyword)
                    guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(map(value))
                } catch { return .failure(.unexpected) }
            }, detail: { id in
                guard let item = refs[id] else { return .failure(.invalidResponse) }
                do {
                    let result = try await repo.detail(login: login, activity: item)
                    guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(ActivityDetail(title: value.title, text: value.description_ ?? "",
                                                   fields: ActivityField.visible(value.fields, detail: true)))
                } catch { return .failure(.unexpected) }
            }, canContinueOfficial: { login.canContinueOfficial() }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) },
               webURL: URL(string: login.loginUrl) ?? ShiguangWebPolicy.entry,
               allowsWeb: { login.allowsWebNavigation(url: $0) },
               isWebCallback: { login.isWebCallback(url: $0) }))
        } catch { return .failure(.unexpected) }
    }
}

struct ActivityWebAttempt: Identifiable, Equatable { let id: UUID; let generation: UUID }
@MainActor @Observable final class ShiguangModel {
    private let service: any ActivityService
    private var generation = UUID()
    private var readID = UUID()
    private var token: SchoolAccountAuthorizationToken?
    private var active: ActivityAttempt?
    private(set) var web: ActivityWebAttempt?
    private(set) var items: [ActivityRow]?
    private(set) var detail: ActivityDetail?
    private(set) var next: Int?
    private(set) var busy = false
    private(set) var issue: PocketIssue?
    private(set) var selectedKeyword = ""
    var keyword = ""
    var visibleItems: [ActivityRow]? { token?.isValid() == true ? items : nil }
    var visibleDetail: ActivityDetail? { token?.isValid() == true ? detail : nil }
    init(service: (any ActivityService)? = nil) { self.service = service ?? ActivityKitService() }
    func sync(account: SchoolAccountModel) async {
        guard !busy else { return }; clear()
        guard account.hasSavedAccount, let t = account.authorizationToken(), t.isValid() else { issue = .authRequired; return }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let value = try account.credentialForLogin(), account.revision == revision, account.authorizationToken() === t, t.isValid() else { issue = .superseded; return }
            credential = value
        } catch { issue = .storage; return }
        token = t; busy = true
        let current = generation
        let result = await service.begin()
        guard generation == current, t.isValid() else {
            if case .success(let old) = result { old.cancel(); await old.end() }; return
        }
        switch result {
        case .failure(let error): issue = error; busy = false
        case .success(let attempt):
            active = attempt
            let result = await attempt.authenticate(credential, t)
            guard generation == current, t.isValid() else { return }
            switch result {
            case .success(let value): show(value); busy = false
            case .failure(.authRequired):
                busy = false
                if attempt.canContinueOfficial() { web = ActivityWebAttempt(id: UUID(), generation: current) }
                else { issue = .authRequired; close() }
            case .failure(let error): busy = false; issue = error; close()
            }
        }
    }
    func callback(_ raw: String, webAttempt: ActivityWebAttempt) async {
        guard web == webAttempt, webAttempt.generation == generation, !busy, let t = token, t.isValid(), let attempt = active else { return }
        web = nil; busy = true
        let current = generation
        let result = await attempt.callback(raw, t)
        guard current == generation, t.isValid() else { return }
        busy = false
        switch result { case .success(let value): show(value); case .failure(let error): issue = error; close() }
    }
    func webURL(for candidate: ActivityWebAttempt) -> URL? {
        guard web == candidate, candidate.generation == generation, token?.isValid() == true else { return nil }
        return active?.webURL
    }
    func allowsWeb(_ url: String, attempt: ActivityWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, token?.isValid() == true else { return false }
        return active?.allowsWeb(url) == true
    }
    func isWebCallback(_ url: String, attempt: ActivityWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, token?.isValid() == true else { return false }
        return active?.isWebCallback(url) == true
    }
    func load(page: Int, keyword: String) async {
        guard !busy, let t = token, t.isValid(), let attempt = active else { return }
        let current = generation, read = UUID(); readID = read; busy = true; issue = nil; detail = nil; items = nil; next = nil
        let result = await attempt.page(page, keyword)
        guard generation == current, readID == read, t.isValid() else { return }
        busy = false
        switch result {
        case .success(let value): selectedKeyword = keyword; show(value)
        case .failure(let error):
            issue = error
            if error == .authRequired || error == .superseded { items = nil; detail = nil; next = nil; close() }
        }
    }
    func open(_ row: ActivityRow) async {
        guard !busy, visibleItems?.contains(row) == true, let t = token, t.isValid(), let attempt = active else { return }
        let current = generation, read = UUID(); readID = read; busy = true; detail = nil; issue = nil
        let result = await attempt.detail(row.id)
        guard generation == current, readID == read, t.isValid() else { return }
        busy = false
        switch result {
        case .success(let value): detail = value
        case .failure(let error):
            issue = error
            if error == .authRequired || error == .superseded { items = nil; detail = nil; next = nil; close() }
        }
    }
    private func show(_ page: ActivityPage) { items = page.rows; next = page.next; detail = nil; issue = nil }
    func clear() { generation = UUID(); readID = UUID(); close(); token = nil; web = nil; items = nil; detail = nil; next = nil; selectedKeyword = ""; keyword = ""; busy = false; issue = nil }
    private func close() { if let attempt = active { active = nil; attempt.cancel(); Task { await attempt.end() } } }
}
