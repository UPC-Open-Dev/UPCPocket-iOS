import Foundation
import Observation
import UPCPocketKit

struct LibraryReadLogin {
    let complete: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<String, PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}

@MainActor protocol LibraryReadLoginService {
    func begin() async -> Result<LibraryReadLogin, PocketIssue>
}

@MainActor struct LibraryReadKitService: LibraryReadLoginService {
    func begin() async -> Result<LibraryReadLogin, PocketIssue> {
        let repo = UpcPocket.shared.createTangdaowanLoginRepository()
        do {
            let login = try await repo.beginLogin()
            return .success(LibraryReadLogin(complete: { credential, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeSavedLogin(login: login, username: credential.username,
                                                                   password: credential.password, authorization: gate)
                    guard let appToken = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    guard let value = appToken.takeIfCurrent() else { return .failure(.superseded) }
                    return .success(value)
                } catch { return .failure(.unexpected) }
            }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) }))
        } catch { return .failure(.unexpected) }
    }
}

@MainActor protocol LibraryReadServing {
    func newAttempt(authorization: SchoolAccountAuthorizationToken) -> any LibraryReadServing
    func invalidate()
    func authenticate(_ token: String, alreadySeatToken: Bool, isCurrent: () -> Bool) async throws -> LibrarySession
    func filters(_ token: String) async throws -> LibraryFilters
    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom]
}

extension LibraryReadServing {
    func newAttempt(authorization: SchoolAccountAuthorizationToken) -> any LibraryReadServing { self }
    func invalidate() { }
}

@MainActor struct LibraryReadRepository: LibraryReadServing {
    private let repository: LibraryRepository
    private let transport: LibraryRepository.Transport?
    init(authorization: SchoolAccountAuthorizationToken? = nil, transport: LibraryRepository.Transport? = nil) {
        self.transport = transport
        repository = LibraryRepository(enabled: true, transport: transport, readOnly: true, authorization: authorization)
    }
    func newAttempt(authorization: SchoolAccountAuthorizationToken) -> any LibraryReadServing {
        LibraryReadRepository(authorization: authorization, transport: transport)
    }
    func invalidate() { repository.invalidateReadScope() }
    func authenticate(_ token: String, alreadySeatToken: Bool, isCurrent: () -> Bool) async throws -> LibrarySession {
        try await repository.authenticateReadOnly(token, alreadySeatToken: alreadySeatToken, isCurrent: isCurrent)
    }
    func filters(_ token: String) async throws -> LibraryFilters { try await repository.filters(token) }
    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom] {
        try await repository.rooms(token, building: building, date: date)
    }
}

struct LibraryReadWebAttempt: Equatable, Identifiable {
    let generation: UUID
    let id: UUID
}

@MainActor @Observable final class LibraryReadOnlyModel {
    private let loginService: any LibraryReadLoginService
    private let repositoryFactory: any LibraryReadServing
    private var repository: (any LibraryReadServing)?
    private var generation = UUID()
    private var requestID = UUID()
    private var login: LibraryReadLogin?
    private var accountToken: SchoolAccountAuthorizationToken?
    private var username: String?
    private var session: LibrarySession?
    private var operation: Task<Void, Never>?
    private(set) var webAttempt: LibraryReadWebAttempt?
    private(set) var webError: String?
    var showWeb: Bool { webAttempt != nil }
    private(set) var busy = false
    private(set) var error: String?
    private(set) var filters: LibraryFilters?
    private(set) var building: LibraryBuilding?
    private(set) var date: String?
    private(set) var rooms: [LibraryRoom]?

    init(loginService: (any LibraryReadLoginService)? = nil, repository: (any LibraryReadServing)? = nil) {
        self.loginService = loginService ?? LibraryReadKitService()
        self.repositoryFactory = repository ?? LibraryReadRepository()
    }

    var isAuthorized: Bool { session != nil && accountToken?.isValid() == true }
    var visibleRooms: [LibraryRoom]? { isAuthorized ? rooms : nil }
    var visibleFilters: LibraryFilters? { isAuthorized ? filters : nil }

    func start(account: SchoolAccountModel) {
        guard !busy else { return }
        clear()
        guard account.hasSavedAccount, let token = account.authorizationToken(), token.isValid() else {
            error = "请先在学校账号中保存账号和密码。"; return
        }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let value = try account.credentialForLogin(), token.isValid(), account.revision == revision,
                  account.authorizationToken() === token else { error = "账号已变化，请重新同步。"; return }
            credential = value
        } catch { self.error = "无法读取学校账号，请解锁设备后重试。"; return }
        accountToken = token
        repository = repositoryFactory.newAttempt(authorization: token)
        username = credential.username
        let run = generation
        busy = true
        operation = Task { @MainActor in
            let result = await loginService.begin()
            guard current(run, token) else {
                if case .success(let stale) = result { stale.cancel(); await stale.end() }
                return
            }
            switch result {
            case .failure(let issue): busy = false; error = issue.title
            case .success(let attempt):
                login = attempt
                let completed = await attempt.complete(credential, token)
                guard current(run, token) else { return }
                switch completed {
                case .success(let appToken): await accept(appToken, alreadySeatToken: false, run: run, token: token)
                case .failure(.authRequired): busy = false; webAttempt = LibraryReadWebAttempt(generation: run, id: UUID())
                case .failure(let issue): busy = false; error = issue.title; closeLogin()
                }
            }
        }
    }

    func acceptWeb(_ value: String, alreadySeatToken: Bool, attempt: LibraryReadWebAttempt) {
        guard webAttempt == attempt, !busy, let token = accountToken, current(attempt.generation, token) else { return }
        webAttempt = nil
        busy = true
        let run = generation
        operation = Task { @MainActor in await accept(value, alreadySeatToken: alreadySeatToken, run: run, token: token) }
    }

    func webFailed(_ message: String, attempt: LibraryReadWebAttempt) {
        guard webAttempt == attempt, let token = accountToken, current(attempt.generation, token) else { return }
        webError = message
    }

    func reloadWeb(attempt: LibraryReadWebAttempt) {
        guard webAttempt == attempt, let token = accountToken, current(attempt.generation, token) else { return }
        webError = nil
        webAttempt = LibraryReadWebAttempt(generation: attempt.generation, id: UUID())
    }

    private func accept(_ value: String, alreadySeatToken: Bool, run: UUID, token: SchoolAccountAuthorizationToken) async {
        do {
            guard let repository = self.repository else { return }
            let verified = try await token.authorizedRead { [weak self, weak token] in
                guard token.map({ self?.current(run, $0) == true }) == true else { throw CancellationError() }
                return try await repository.authenticate(value, alreadySeatToken: alreadySeatToken) { [weak self, weak token] in
                    guard let token else { return false }
                    return self?.current(run, token) == true
                }
            }
            guard current(run, token), let username,
                  verified.user.username.trimmingCharacters(in: .whitespacesAndNewlines) == username.trimmingCharacters(in: .whitespacesAndNewlines) else {
                if current(run, token) { error = "图书馆账号与已保存的学校账号不一致，请使用本人账号。"; busy = false; closeLogin() }
                return
            }
            session = verified
            closeLogin()
            let result = try await token.authorizedRead { try await repository.filters(verified.token) }
            guard current(run, token) else { return }
            filters = result
            building = result.buildings.first
            date = result.dates.first
            busy = false
            operation = nil
            loadRooms()
        } catch {
            guard current(run, token) else { return }
            busy = false
            self.error = errorMessage(error)
            if (error as? LibraryIssue) == .signInRequired {
                session = nil; filters = nil; rooms = nil; self.repository?.invalidate(); self.repository = nil
            }
            closeLogin()
        }
    }

    func select(building id: String) {
        guard let choice = filters?.buildings.first(where: { $0.id == id }), choice != building else { return }
        building = choice; loadRooms()
    }
    func select(date value: String) {
        guard filters?.dates.contains(value) == true, value != date else { return }
        date = value; loadRooms()
    }
    func loadRooms() {
        guard isAuthorized, let session, let token = accountToken, let building, let date, let repository else { return }
        operation?.cancel()
        requestID = UUID()
        let request = requestID, run = generation
        rooms = nil; error = nil; busy = true
        operation = Task { @MainActor in
            guard current(run, token), request == requestID else { return }
            do {
                let result = try await token.authorizedRead {
                    try await repository.rooms(session.token, building: building.id, date: date)
                }
                guard current(run, token), request == requestID else { return }
                rooms = result; busy = false
            } catch {
                guard current(run, token), request == requestID else { return }
                busy = false; self.error = errorMessage(error)
                if (error as? LibraryIssue) == .signInRequired {
                    self.session = nil; filters = nil; rooms = nil; self.repository?.invalidate(); self.repository = nil
                }
            }
        }
    }
    func clear() {
        generation = UUID(); requestID = UUID()
        operation?.cancel(); operation = nil
        repository?.invalidate(); repository = nil
        closeLogin()
        accountToken = nil; username = nil; session = nil; webAttempt = nil; webError = nil; busy = false
        filters = nil; building = nil; date = nil; rooms = nil; error = nil
    }
    private func closeLogin() {
        guard let login else { return }
        self.login = nil
        login.cancel()
        Task { await login.end() }
    }
    private func current(_ run: UUID, _ token: SchoolAccountAuthorizationToken) -> Bool {
        run == generation && token.isValid() && accountToken === token && !Task.isCancelled
    }
    private func errorMessage(_ error: Error) -> String {
        (error as? LibraryIssue)?.localizedDescription ?? "暂时无法读取图书馆数据，请重试。"
    }
}
