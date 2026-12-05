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
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var weekReadID = UUID()
    @ObservationIgnored private var todayReadID = UUID()
    @ObservationIgnored private var syncAfterLogin = false

    private static let pendingCleanupKey = "timetable.pendingCleanup"

    init(service: any TimetableService, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.defaults = defaults
        self.now = now
    }

    var allowsWeekActions: Bool {
        !session.isChanging && session != .cleanupRequired && !isSyncing && !index.isLoading
    }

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
        cacheRevision += 1
    }

    func loadHome(on day: String) async {
        let readID = UUID()
        homeReadID = readID
        homeDay = day
        guard !session.isChanging else { home = .idle; return }
        if session == .cleanupRequired {
            if case .failed(let issue) = index { home = .failed(issue) }
            else { home = .failed(.storage) }
            return
        }
        guard index.value != nil else {
            if case .failed(let issue) = index { home = .failed(issue) } else { home = .loading }
            return
        }
        home = .loading
        let currentSession = sessionID
        let result = await service.cachedWeek(on: day)
        guard readID == homeReadID, currentSession == sessionID, !Task.isCancelled else { return }
        home = LoadPhase(result)
    }

    func refreshHome(on day: String) async {
        guard !session.isChanging, session != .cleanupRequired, !index.isLoading else { return }
        if index.value != nil {
            await loadHome(on: day)
            return
        }
        let readID = UUID()
        let currentSession = sessionID
        let revision = cacheRevision
        homeIndexReadID = readID
        homeReadID = readID
        homeDay = day
        home = .loading
        let result = await service.cachedIndex()
        guard readID == homeIndexReadID, currentSession == sessionID, revision == cacheRevision, !Task.isCancelled else { return }
        index = LoadPhase(result)
        if case .failure(let issue) = result {
            if homeReadID == readID { home = .failed(issue) }
            else if let latestDay = homeDay { await loadHome(on: latestDay) }
        } else if let latestDay = homeDay {
            await loadHome(on: latestDay)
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
        guard index.value != nil, !session.isChanging, force || todayDay != day else { return }
        let readID = UUID()
        let currentSession = sessionID
        todayReadID = readID
        todayDay = day
        today = .loading
        let result = await service.cachedWeek(on: day)
        guard readID == todayReadID, currentSession == sessionID else { return }
        today = LoadPhase(result)
    }

    func synchronize() async {
        guard allowsWeekActions else { return }
        guard session == .signedIn else {
            await beginLogin(thenSync: true)
            return
        }
        guard let selection, index.value?.contains(selection) == true else { return }
        let currentSession = sessionID
        weekReadID = UUID()
        isSyncing = true
        notice = nil
        if week.value == nil { week = .loading }

        let result = await service.syncWeek(selection)
        guard currentSession == sessionID else { return }
        isSyncing = false
        switch result {
        case .success(let savedWeek):
            invalidateHome()
            week = .ready(savedWeek)
            await loadToday(on: CampusClock.day(now()), force: true)
        case .failure(let issue):
            if issue == .authRequired || issue == .superseded { session = .signedOut }
            if week.value == nil {
                week = .failed(issue)
            } else {
                notice = issue
            }
        }
    }

    func beginLogin(thenSync: Bool = false) async {
        guard allowsWeekActions, session == .signedOut else { return }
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
        session = .verifying
        let result = await attempt.complete(landing, cookies)
        guard currentSession == sessionID else { return }
        switch result {
        case .success(let info):
            let day = CampusClock.day(now())
            let requested = selection.flatMap { info.contains($0) ? $0 : nil }
            index = .ready(info)
            selection = syncAfterLogin ? (requested ?? info.suggestedWeek(on: day)) : info.suggestedWeek(on: day)
            week = .failed(.cacheMissing)
            today = .failed(.cacheMissing)
            todayDay = nil
            session = .signedIn
            invalidateHome()
            login = nil
            if syncAfterLogin {
                await synchronize()
            } else {
                await loadToday(on: day)
            }
        case .failure(let issue):
            await attempt.cancel()
            guard currentSession == sessionID else { return }
            session = .signedOut
            login = nil
            await resumeCacheReads()
            if currentSession == sessionID { notice = issue }
        }
    }

    func cancelLogin() async {
        guard session == .awaiting, let attempt = login else { return }
        session = .cancelling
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
        invalidateHome()
        session = .clearing
        index = .idle
        selection = nil
        week = .idle
        today = .idle
        todayDay = nil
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
