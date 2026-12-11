import Foundation
import Observation

enum SchoolSession: Equatable {
    case signedOut, opening, awaiting, verifying, cancelling, signedIn, clearing, cleanupRequired

    var isChanging: Bool {
        switch self {
        case .opening, .awaiting, .verifying, .cancelling, .clearing: true
        case .signedOut, .signedIn, .cleanupRequired: false
        }
    }

    var description: String {
        switch self {
        case .signedOut: "未登录"
        case .opening, .awaiting: "等待校园登录"
        case .verifying: "正在验证课表会话"
        case .cancelling: "正在关闭登录"
        case .signedIn: "已登录"
        case .clearing: "正在清除课表缓存"
        case .cleanupRequired: "请重试清除课表缓存"
        }
    }
}

@MainActor
@Observable
final class TimetableModel {
    private(set) var index: LoadPhase<SchoolIndex> = .idle
    private(set) var selection: WeekSelection?
    private(set) var week: LoadPhase<SchoolWeek> = .idle
    private(set) var today: LoadPhase<SchoolWeek> = .idle
    private(set) var todayDay: String?
    private(set) var home: LoadPhase<SchoolWeek> = .idle
    private(set) var homeDay: String?
    private(set) var cacheRevision = 0
    @ObservationIgnored private var homeReadID = UUID()
    @ObservationIgnored private var homeIndexReadID = UUID()
    private(set) var session: SchoolSession = .signedOut
    private(set) var login: SchoolLogin?
    private(set) var notice: PocketIssue?
    private(set) var isSyncing = false

    @ObservationIgnored private let service: any TimetableService
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let diagnostics: DiagnosticSettingsModel?
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var weekReadID = UUID()
    @ObservationIgnored private var todayReadID = UUID()
    @ObservationIgnored private var homeSettled: (day: String, revision: Int, session: UUID)?
    @ObservationIgnored private var todaySettled: (day: String, revision: Int, session: UUID)?
    @ObservationIgnored private var syncAfterLogin = false
    @ObservationIgnored private var loginAuthorization: SchoolAccountAuthorizationToken?
    @ObservationIgnored private var loginJump: (day: String, session: UUID, token: SchoolAccountAuthorizationToken)?

    private static let pendingCleanupKey = "timetable.pendingCleanup"

    init(
        service: any TimetableService,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.service = service
        self.defaults = defaults
        self.now = now
        self.diagnostics = diagnostics
    }

    var allowsWeekActions: Bool {
        !session.isChanging && session != .cleanupRequired && !isSyncing && !index.isLoading
    }

    var sessionGeneration: UUID { sessionID }

    func setLoginJump(day: String, token: SchoolAccountAuthorizationToken) {
        guard session == .opening || session == .awaiting || session == .verifying else { return }
        loginJump = (day, sessionID, token)
    }

    func clearLoginJump() { loginJump = nil }

    func restore() async {
        guard case .idle = index, !session.isChanging else { return }
        if defaults.bool(forKey: Self.pendingCleanupKey) {
            await signOut()
        } else {
            await reloadCache()
        }
    }

    private func invalidateHome() {
        homeReadID = UUID()
        home = .idle
        homeDay = nil
        homeSettled = nil
        cacheRevision += 1
    }

    func loadHome(on day: String, force: Bool = false) async {
        let currentSession = sessionID
        let currentRevision = cacheRevision
        if !force,
           let settled = homeSettled,
           settled.day == day,
           settled.revision == currentRevision,
           settled.session == currentSession {
            return
        }
        let readID = UUID()
        homeReadID = readID
        homeDay = day
        guard !session.isChanging else { home = .idle; homeSettled = nil; return }
        if session == .cleanupRequired {
            if case .failed(let issue) = index { home = .failed(issue) }
            else { home = .failed(.storage) }
            homeSettled = nil
            return
        }
        guard index.value != nil else {
            if case .failed(let issue) = index {
                home = .failed(issue)
                homeSettled = issue == .cacheMissing ? (day, currentRevision, currentSession) : nil
            } else {
                home = .loading
                homeSettled = nil
            }
            return
        }
        home = .loading
        homeSettled = nil
        let result = await service.cachedWeek(on: day)
        guard readID == homeReadID, currentSession == sessionID, currentRevision == cacheRevision, !Task.isCancelled else { return }
        home = LoadPhase(result)
        switch result {
        case .success, .failure(.cacheMissing):
            homeSettled = (day, currentRevision, currentSession)
        case .failure:
            homeSettled = nil
        }
    }

    func refreshHome(on day: String) async {
        guard !session.isChanging, session != .cleanupRequired, !index.isLoading else { return }
        if index.value != nil {
            await loadHome(on: day, force: true)
            return
        }
        let readID = UUID()
        let currentSession = sessionID
        let revision = cacheRevision
        homeIndexReadID = readID
        homeReadID = readID
        homeDay = day
        homeSettled = nil
        home = .loading
        let result = await service.cachedIndex()
        guard readID == homeIndexReadID, currentSession == sessionID, revision == cacheRevision, !Task.isCancelled else { return }
        index = LoadPhase(result)
        homeSettled = nil
        if case .failure(let issue) = result {
            if homeReadID == readID {
                home = .failed(issue)
                if issue == .cacheMissing {
                    homeSettled = (day, revision, currentSession)
                }
            } else if let latestDay = homeDay {
                await loadHome(on: latestDay, force: true)
            }
        } else if let latestDay = homeDay {
            await loadHome(on: latestDay, force: true)
        }
    }

    func reloadCache() async {
        guard allowsWeekActions else { return }
        invalidateHome()
        let currentSession = sessionID
        let previousSelection = selection
        weekReadID = UUID()
        todayReadID = UUID()
        notice = nil
        index = .loading
        week = .idle
        today = .idle
        todayDay = nil
        todaySettled = nil
        let result = await service.cachedIndex()
        guard currentSession == sessionID else { return }
        index = LoadPhase(result)
        cacheRevision += 1
        switch result {
        case .success(let info):
            let day = CampusClock.day(now())
            await loadToday(on: day)
            guard currentSession == sessionID,
                  // Preserve a week the user selected while the home cache was loading.
                  selection == previousSelection else { return }
            if let chosen = previousSelection.flatMap({ info.contains($0) ? $0 : nil })
                ?? today.value?.selection ?? info.suggestedWeek(on: day) {
                await select(chosen)
            }
        case .failure(let issue):
            selection = nil
            week = .failed(issue)
            today = .failed(issue)
        }
    }

    func select(_ choice: WeekSelection) async {
        guard allowsWeekActions, index.value?.contains(choice) == true else { return }
        selection = choice
        notice = nil
        let readID = UUID()
        let currentSession = sessionID
        weekReadID = readID
        week = .loading
        let result = await service.cachedWeek(choice)
        guard readID == weekReadID, currentSession == sessionID else { return }
        week = LoadPhase(result)
    }

    func loadToday(on day: String, force: Bool = false) async {
        let currentSession = sessionID
        let currentRevision = cacheRevision
        guard index.value != nil, !session.isChanging else { return }
        if !force,
           let settled = todaySettled,
           settled.day == day,
           settled.revision == currentRevision,
           settled.session == currentSession {
            return
        }
        let readID = UUID()
        todayReadID = readID
        todayDay = day
        todaySettled = nil
        today = .loading
        let result = await service.cachedWeek(on: day)
        guard readID == todayReadID, currentSession == sessionID, currentRevision == cacheRevision, !Task.isCancelled else { return }
        today = LoadPhase(result)
        switch result {
        case .success, .failure(.cacheMissing):
            todaySettled = (day, currentRevision, currentSession)
        case .failure:
            todaySettled = nil
        }
    }

    func synchronize(account: SchoolAccountModel? = nil, authorization: SchoolAccountAuthorizationToken? = nil) async {
        guard allowsWeekActions else { return }
        guard session == .signedIn else {
            await beginLogin(thenSync: true, account: account)
            return
        }
        guard authorization?.isValid() != false,
              let selection, index.value?.contains(selection) == true else { return }
        let currentSession = sessionID
        weekReadID = UUID()
        isSyncing = true
        notice = nil
        if week.value == nil { week = .loading }

        let result = await service.syncWeek(selection)
        guard currentSession == sessionID else { return }
        isSyncing = false
        guard authorization?.isValid() != false else {
            session = .signedOut
            return
        }
        switch result {
        case .success(let savedWeek):
            invalidateHome()
            week = .ready(savedWeek)
            diagnostics?.record(
                module: .timetable,
                action: .queryComplete,
                result: .ok,
                itemCount: savedWeek.days.count
            )
            await loadToday(on: CampusClock.day(now()), force: true)
        case .failure(let issue):
            diagnostics?.record(
                module: .timetable,
                action: .queryFail,
                result: issue == .timeout ? .timeout : .fail,
                reason: DiagnosticReason(issue: issue)
            )
            if issue == .authRequired || issue == .superseded { session = .signedOut }
            if week.value == nil {
                week = .failed(issue)
            } else {
                notice = issue
            }
        }
    }

    func beginLogin(thenSync: Bool = false, account: SchoolAccountModel? = nil,
                    useSavedCredentials: Bool = true) async {
        guard allowsWeekActions, session == .signedOut else { return }
        var token = account?.authorizationToken()
        if account != nil && token == nil { return }
        var credential: SchoolAccountCredential?
        if useSavedCredentials, let account, account.hasSavedAccount {
            credential = try? account.credentialForLogin()
            if token?.isValid() == false {
                // A failed or changed vault read cannot authorize automatic login.
                credential = nil
                token = account.authorizationToken()
                guard token != nil else { return }
            }
        }
        let attemptSession = UUID()
        sessionID = attemptSession
        invalidateHome()
        session = .opening
        notice = nil
        syncAfterLogin = thenSync
        switch await service.beginLogin() {
        case .success(let attempt):
            guard attemptSession == sessionID else {
                await attempt.cancel()
                return
            }
            guard token?.isValid() != false else {
                await attempt.cancel()
                if attemptSession == sessionID { session = .signedOut; await resumeCacheReads() }
                return
            }
            if let token, let credential, let completeSaved = attempt.completeSaved {
                loginAuthorization = token
                session = .verifying
                let result = await completeSaved(credential, token)
                guard attemptSession == sessionID, token.isValid() else {
                    await attempt.cancel()
                    if attemptSession == sessionID {
                        loginAuthorization = nil
                        session = .signedOut
                        await resumeCacheReads()
                    }
                    return
                }
                switch result {
                case .success(let info):
                    await acceptLogin(info, sessionID: attemptSession)
                case .failure(.authRequired):
                    login = attempt
                    session = .awaiting
                case .failure(let issue):
                    loginAuthorization = nil
                    await attempt.cancel()
                    guard attemptSession == sessionID else { return }
                    session = .signedOut
                    await resumeCacheReads()
                    if attemptSession == sessionID { notice = issue }
                }
                return
            }
            loginAuthorization = token
            login = attempt
            session = .awaiting
        case .failure(let issue):
            guard attemptSession == sessionID else { return }
            session = .signedOut
            await resumeCacheReads()
            if attemptSession == sessionID { notice = issue }
        }
    }

    func completeLogin(id: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard session == .awaiting, let attempt = login, attempt.id == id,
              attempt.isLandingPage(landing) else { return }
        let currentSession = sessionID
        guard loginAuthorization?.isValid() != false else {
            loginAuthorization = nil
            login = nil
            session = .cancelling
            await attempt.cancel()
            guard currentSession == sessionID else { return }
            session = .signedOut
            await resumeCacheReads()
            return
        }
        session = .verifying
        let result: Result<SchoolIndex, PocketIssue>
        if let token = loginAuthorization, let complete = attempt.completeAuthorized {
            result = await complete(landing, cookies, token)
        } else {
            result = await attempt.complete(landing, cookies)
        }
        guard currentSession == sessionID else { return }
        guard loginAuthorization?.isValid() != false else {
            loginAuthorization = nil
            login = nil
            await attempt.cancel()
            guard currentSession == sessionID else { return }
            session = .signedOut
            await resumeCacheReads()
            return
        }
        switch result {
        case .success(let info):
            await acceptLogin(info, sessionID: currentSession)
        case .failure(let issue):
            await attempt.cancel()
            guard currentSession == sessionID else { return }
            loginAuthorization = nil
            session = .signedOut
            login = nil
            await resumeCacheReads()
            if currentSession == sessionID { notice = issue }
        }
    }

    private func acceptLogin(_ info: SchoolIndex, sessionID currentSession: UUID) async {
        guard currentSession == sessionID, loginAuthorization?.isValid() != false else { return }
        diagnostics?.record(module: .timetable, action: .authComplete, result: .ok)
        let day = CampusClock.day(now())
        let jump = loginJump
        loginJump = nil
        let jumpWeek = jump?.session == currentSession && jump?.token.isValid() == true
            ? jump.flatMap { info.activeWeek(on: $0.day) } : nil
        let requested = jumpWeek
            ?? selection.flatMap { info.contains($0) ? $0 : nil }
        index = .ready(info)
        selection = (syncAfterLogin || jumpWeek != nil) ? (requested ?? info.suggestedWeek(on: day)) : info.suggestedWeek(on: day)
        week = .failed(.cacheMissing)
        today = .failed(.cacheMissing)
        todayDay = nil
        todaySettled = nil
        session = .signedIn
        invalidateHome()
        login = nil
        let authorization = loginAuthorization
        loginAuthorization = nil
        if syncAfterLogin { await synchronize(authorization: authorization) }
        else { await loadToday(on: day) }
    }

    func cancelLogin() async {
        guard session == .awaiting, let attempt = login else { return }
        session = .cancelling
        loginAuthorization = nil
        login = nil
        await attempt.cancel()
        session = .signedOut
        await resumeCacheReads()
    }

    enum AccountChangeError: Error { case busy, cleanup(PocketIssue) }

    func signOut() async {
        try? await clearSessionAndCache(commit: {})
    }

    // The synchronous commit runs before clearing is released, so another window
    // cannot start a timetable login between cleanup and the Keychain mutation.
    func clearSessionAndCache(commit: () throws -> Void) async throws {
        guard !session.isChanging else { throw AccountChangeError.busy }
        sessionID = UUID()
        loginJump = nil
        loginAuthorization = nil
        invalidateHome()
        session = .clearing
        index = .idle
        selection = nil
        week = .idle
        today = .idle
        todayDay = nil
        todaySettled = nil
        notice = nil
        isSyncing = false
        defaults.set(true, forKey: Self.pendingCleanupKey)
        switch await service.signOut() {
        case .success:
            defaults.removeObject(forKey: Self.pendingCleanupKey)
            index = .failed(.cacheMissing)
            week = .failed(.cacheMissing)
            today = .failed(.cacheMissing)
            defer { session = .signedOut }
            try commit()
        case .failure(let issue):
            session = .cleanupRequired
            index = .failed(issue)
            week = .failed(issue)
            today = .failed(issue)
            throw AccountChangeError.cleanup(issue)
        }
    }

    func time(for period: Int) -> BellTime? {
        service.time(for: period)
    }

    func time(for course: CourseMeeting) -> BellTime? {
        if let imported = course.importedTime { return imported }
        guard let start = time(for: course.firstPeriod), let end = time(for: course.lastPeriod) else { return nil }
        return BellTime(startsAt: start.startsAt, endsAt: end.endsAt)
    }

    func cachedWeekForWidget(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        guard !session.isChanging, session != .cleanupRequired else {
            return .failure(.storage)
        }
        return await service.cachedWeek(on: day)
    }

    private func resumeCacheReads() async {
        let currentSession = sessionID
        let day = CampusClock.day(now())
        if today.isLoading { await loadToday(on: day, force: true) }
        guard currentSession == sessionID, let info = index.value else { return }
        switch week {
        case .idle, .loading:
            if let choice = selection.flatMap({ info.contains($0) ? $0 : nil })
                ?? today.value?.selection ?? info.suggestedWeek(on: day) {
                await select(choice)
            }
        case .ready, .failed:
            break
        }
    }
}
