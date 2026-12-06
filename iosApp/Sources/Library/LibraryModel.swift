import Foundation
import Observation
import Security

enum LibraryWrite: Hashable {
    case reserve(LibraryBooking)
    case cancel(LibraryReservation)

    var summary: String {
        switch self {
        case .reserve(let booking):
            "\(booking.room.name) · \(booking.seat.name)\n\(booking.date) \(booking.start.label)–\(booking.end.label)"
        case .cancel(let reservation):
            "\(reservation.location)\n\(reservation.date) \(reservation.begin)–\(reservation.end)"
        }
    }
}

@MainActor
@Observable
final class LibraryModel {
    private(set) var user: LibraryUser?
    private(set) var filters: LibraryFilters?
    private(set) var building: LibraryBuilding?
    private(set) var date: String?
    private(set) var rooms: [LibraryRoom]?
    private(set) var room: LibraryRoom?
    private(set) var layout: LibraryLayout?
    private(set) var seat: LibrarySeat?
    private(set) var startTimes: [LibraryTime] = []
    private(set) var endTimes: [LibraryTime] = []
    private(set) var start: LibraryTime?
    private(set) var end: LibraryTime?
    private(set) var reservations: [LibraryReservation]?
    private(set) var history: [LibraryReservation]?
    private(set) var canLoadMoreHistory = true
    private(set) var historyError: String?
    private(set) var isLoadingHistory = false
    private(set) var isLoading = false
    private(set) var isSigningIn = false
    private(set) var isLoadingReservations = false
    private(set) var isWriting = false
    private(set) var error: String?
    private(set) var reservationError: String?
    private(set) var feedback: String?
    private(set) var confirmedReservation: LibraryReservation?
    private(set) var reservationConflict: String?

    @ObservationIgnored private let baseRepository: LibraryRepository
    @ObservationIgnored private var repository: LibraryRepository
    @ObservationIgnored private let loginService: any LibraryLoginService
    @ObservationIgnored private var login: LibraryLogin?
    @ObservationIgnored private var loginTask: Task<Void, Never>?
    @ObservationIgnored private var accountToken: SchoolAccountAuthorizationToken?
    @ObservationIgnored private var pageToken = SchoolAccountAuthorizationToken()
    private(set) var webAttempt: LibraryWebAttempt?
    private(set) var webError: String?
    private var session: LibrarySession?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var browserRequest = UUID()
    @ObservationIgnored private var reservationRequest = UUID()
    @ObservationIgnored private var historyPage = 1
    @ObservationIgnored private let verificationDelays: [Duration]
    @ObservationIgnored private let pendingStorageKey: String?
    @ObservationIgnored private var loadedPendingBookings = false
    private var pendingBookings: [WriteKey: PendingBooking] = [:]
    @ObservationIgnored private var activeReservationCheck: WriteKey?
    private var conflictingBooking: WriteKey?
    @ObservationIgnored private var attempted: Set<WriteKey> = []

    private struct PendingBooking: Codable {
        let booking: LibraryBooking
        let existingIDs: Set<String>
    }

    private enum WriteKey: Hashable, Codable {
        case book(user: String, room: String, seat: String, date: String, start: String, end: String)
        case cancel(user: String, reservation: String)

        init(user: String, action: LibraryWrite) {
            switch action {
            case .reserve(let booking):
                self = .book(user: user, room: booking.room.id, seat: booking.seat.id, date: booking.date, start: booking.start.id, end: booking.end.id)
            case .cancel(let reservation):
                self = .cancel(user: user, reservation: reservation.id)
            }
        }
    }

    init(repository: LibraryRepository? = nil, loginService: (any LibraryLoginService)? = nil,
         verificationDelays: [Duration] = [.zero, .seconds(1), .seconds(3)], pendingStorageKey: String? = nil) {
        let base = repository ?? LibraryRepository()
        self.baseRepository = base
        self.repository = base
        self.loginService = loginService ?? LibraryKitService()
        self.verificationDelays = verificationDelays
        self.pendingStorageKey = pendingStorageKey ?? (repository == nil ? "pending-bookings" : nil)
    }

    var isAuthorized: Bool { session != nil && accountToken?.isValid() == true }
    var sessionID: UUID? { isAuthorized ? generation : nil }

    var isBookingAwaitingVerification: Bool {
        guard let id = user?.id, let booking else { return false }
        let key = WriteKey(user: id, action: .reserve(booking))
        return pendingBookings[key] != nil || conflictingBooking == key
    }

    var booking: LibraryBooking? {
        guard let room, let date, let seat, let start, let end else { return nil }
        return LibraryBooking(room: room, date: date, seat: seat, start: start, end: end)
    }

    /// Active records as shown by the school's own "我的预约" page. The current
    /// endpoint only exposes today's in-use seat; future bookings, including the
    /// seat that was just reserved, live in the paginated history endpoint.
    var activeReservations: [LibraryReservation] {
        Self.mergedReservations(reservations ?? [], history ?? [])
            .filter(\.isActive)
            .sorted { ($0.date, $0.begin, $0.end) < ($1.date, $1.begin, $1.end) }
    }

    var pastReservations: [LibraryReservation] {
        Self.mergedReservations(reservations ?? [], history ?? [])
            .filter { !$0.isActive }
            .sorted { ($0.date, $0.begin, $0.end) > ($1.date, $1.begin, $1.end) }
    }

    private var combinedReservations: [LibraryReservation] {
        Self.mergedReservations(reservations ?? [], history ?? [])
    }

    private static func mergedReservations(_ current: [LibraryReservation],
                                           _ archived: [LibraryReservation]) -> [LibraryReservation] {
        var seen = Set<String>()
        return (current + archived).filter { seen.insert($0.id).inserted }
    }

    func start(account: SchoolAccountModel) {
        guard !isSigningIn, !isWriting else { return }
        clear()
        guard account.hasSavedAccount, let token = account.authorizationToken(), token.isValid() else {
            error = "请先在设置中保存学校账号和密码。"
            return
        }
        let credential: SchoolAccountCredential
        do {
            guard let saved = try account.credentialForLogin(),
                  account.authorizationToken() === token, token.isValid() else {
                error = "学校账号已变化，请重新登录。"
                return
            }
            credential = saved
        } catch {
            self.error = "无法读取学校账号，请解锁设备后重试。"
            return
        }
        accountToken = token
        repository = baseRepository.scoped(account: token, page: pageToken)
        let run = generation
        isSigningIn = true
        loginTask = Task {
            let result = await loginService.begin()
            guard loginIsCurrent(run) else {
                if case .success(let stale) = result {
                    stale.cancel()
                    await stale.end()
                }
                return
            }
            switch result {
            case .failure(let issue):
                finishLogin(error: issue.title)
            case .success(let attempt):
                login = attempt
                let completed = await attempt.complete(credential, token)
                guard loginIsCurrent(run) else { return }
                switch completed {
                case .success(let value):
                    await accept(value, alreadySeatToken: false, username: credential.username, run: run)
                case .failure(.authRequired):
                    closeLogin()
                    webAttempt = LibraryWebAttempt(generation: run, id: UUID(), username: credential.username)
                    loginTask = nil
                    isSigningIn = false
                case .failure(let issue):
                    finishLogin(error: issue.title)
                }
            }
        }
    }

    func acceptWeb(_ value: String, alreadySeatToken: Bool, attempt: LibraryWebAttempt) {
        guard webAttempt == attempt, !isSigningIn, loginIsCurrent(attempt.generation) else { return }
        webAttempt = nil
        webError = nil
        isSigningIn = true
        loginTask = Task {
            await accept(value, alreadySeatToken: alreadySeatToken, username: attempt.username, run: attempt.generation)
        }
    }

    func webFailed(_ message: String, attempt: LibraryWebAttempt) {
        guard webAttempt == attempt, loginIsCurrent(attempt.generation) else { return }
        webError = message
    }

    func reloadWeb(attempt: LibraryWebAttempt) {
        guard webAttempt == attempt, loginIsCurrent(attempt.generation) else { return }
        webError = nil
        webAttempt = LibraryWebAttempt(generation: attempt.generation, id: UUID(), username: attempt.username)
    }

    private func accept(_ value: String, alreadySeatToken: Bool, username: String, run: UUID) async {
        guard loginIsCurrent(run) else { return }
        do {
            let verified = try await repository.authenticate(value, alreadySeatToken: alreadySeatToken)
            guard loginIsCurrent(run) else { return }
            guard verified.user.username.trimmingCharacters(in: .whitespacesAndNewlines) ==
                    username.trimmingCharacters(in: .whitespacesAndNewlines) else {
                finishLogin(error: LibraryIssue.accountChanged.localizedDescription)
                return
            }
            session = verified
            user = verified.user
            try? loadPendingBookings()
            finishLogin()
        } catch {
            guard loginIsCurrent(run) else { return }
            finishLogin(error: error.localizedDescription)
        }
    }

    private func loginIsCurrent(_ run: UUID) -> Bool {
        run == generation && accountToken?.isValid() == true && !Task.isCancelled
    }

    private func finishLogin(error: String? = nil) {
        closeLogin()
        loginTask = nil
        self.error = error
        isSigningIn = false
    }

    private func closeLogin() {
        guard let login else { return }
        self.login = nil
        login.cancel()
        Task { await login.end() }
    }

    func clear() {
        invalidateSession()
        error = nil
    }

    private func invalidateSession() {
        generation = UUID()
        pageToken.invalidate()
        pageToken = SchoolAccountAuthorizationToken()
        accountToken = nil
        loginTask?.cancel()
        loginTask = nil
        closeLogin()
        webAttempt = nil
        webError = nil
        isSigningIn = false
        browserRequest = UUID()
        reservationRequest = UUID()
        session = nil
        user = nil
        filters = nil
        building = nil
        date = nil
        rooms = nil
        room = nil
        layout = nil
        clearSeat()
        reservations = nil
        confirmedReservation = nil
        reservationConflict = nil
        conflictingBooking = nil
        reservationError = nil
        history = nil
        historyPage = 1
        historyError = nil
        isLoadingHistory = false
        canLoadMoreHistory = true
        isLoading = false
        isLoadingReservations = false
        feedback = nil
    }

    func loadFilters() async {
        guard isAuthorized, let session else { return }
        let run = generation
        await browse { request in
            let value = try await self.repository.filters(session.token)
            guard self.browserRequest == request, self.isAuthorized, !Task.isCancelled else { return }
            self.filters = value
            self.building = value.buildings.first
            self.date = value.dates.first
        }
        guard run == generation, !Task.isCancelled else { return }
        await loadRooms()
    }

    func selectBuilding(_ id: String) async {
        guard !isWriting, let choice = filters?.buildings.first(where: { $0.id == id }), choice != building else { return }
        building = choice
        await loadRooms()
    }

    func selectDate(_ choice: String) async {
        guard !isWriting, filters?.dates.contains(choice) == true, choice != date else { return }
        date = choice
        await loadRooms()
    }

    func loadRooms() async {
        guard isAuthorized, let session, let building, let date else { return }
        rooms = nil
        room = nil
        layout = nil
        clearSeat()
        await browse { request in
            let result = try await self.repository.rooms(session.token, building: building.id, date: date)
            guard self.browserRequest == request, self.isAuthorized, !Task.isCancelled else { return }
            self.rooms = result
        }
    }

    func selectRoom(_ choice: LibraryRoom) async {
        guard !isWriting, rooms?.contains(choice) == true, let session, let date else { return }
        room = choice
        layout = nil
        clearSeat()
        await browse { request in
            let result = try await self.repository.layout(session.token, room: choice.id, date: date)
            guard self.browserRequest == request, self.isAuthorized, !Task.isCancelled else { return }
            self.layout = result
        }
    }

    func selectSeat(_ choice: LibrarySeat) async {
        guard !isWriting, choice.selectable, layout?.seats.contains(choice) == true, let session, let date else { return }
        clearSeat()
        seat = choice
        await browse { request in
            let result = try await self.repository.startTimes(session.token, seat: choice.id, date: date)
            guard self.browserRequest == request, self.isAuthorized, !Task.isCancelled else { return }
            self.startTimes = result
        }
    }

    func chooseStart(_ choice: LibraryTime) async {
        guard !isWriting, startTimes.contains(choice), let session, let seat, let date else { return }
        start = choice
        end = nil
        endTimes = []
        await browse { request in
            let result = try await self.repository.endTimes(session.token, seat: seat.id, date: date, start: choice.id)
            guard self.browserRequest == request, self.isAuthorized, !Task.isCancelled else { return }
            self.endTimes = result
        }
    }

    func chooseEnd(_ choice: LibraryTime) {
        guard !isWriting, endTimes.contains(choice) else { return }
        end = choice
    }

    func refreshReservations() async {
        guard isAuthorized, let session, !isWriting, !isLoadingReservations else { return }
        let current = generation
        try? loadPendingBookings()
        _ = await readReservations(session)
        guard current == generation else { return }
        await reloadHistory(session)
    }

    @discardableResult
    private func readReservations(_ session: LibrarySession, timeout: TimeInterval = 20) async -> [LibraryReservation]? {
        guard isAuthorized, self.session == session else { return nil }
        let currentSession = generation
        let request = UUID()
        reservationRequest = request
        isLoadingReservations = true
        reservationError = nil
        defer { if reservationRequest == request { isLoadingReservations = false } }
        do {
            let rows = try await repository.reservations(session.token, timeout: timeout)
            guard generation == currentSession, reservationRequest == request, isAuthorized, !Task.isCancelled else { return nil }
            reservations = rows
            recordsDidChange(user: session.user.id)
            return rows
        } catch {
            guard generation == currentSession, reservationRequest == request, isAuthorized, !Task.isCancelled else { return nil }
            handleExpired(error)
            reservationError = error.localizedDescription
            return nil
        }
    }

    /// Read the first page of the school's paginated reservation history. The
    /// official "我的预约" page uses this endpoint; the current endpoint only
    /// reports the seat in use today, so a freshly booked future seat is not
    /// visible there.
    @discardableResult
    private func reloadHistory(_ session: LibrarySession) async -> [LibraryReservation]? {
        guard isAuthorized, self.session == session, !isLoadingHistory else { return nil }
        let currentSession = generation
        isLoadingHistory = true
        historyError = nil
        defer { if generation == currentSession { isLoadingHistory = false } }
        do {
            let page = try await repository.history(session.token, page: 1)
            guard generation == currentSession, isAuthorized, !Task.isCancelled else { return nil }
            history = page.records
            historyPage = 2
            canLoadMoreHistory = page.records.count < page.total
            recordsDidChange(user: session.user.id)
            return page.records
        } catch {
            guard generation == currentSession, isAuthorized, !Task.isCancelled else { return nil }
            handleExpired(error)
            historyError = error.localizedDescription
            return nil
        }
    }

    private func recordsDidChange(user: String) {
        let rows = combinedReservations
        let active = rows.filter(\.isActive)
        if conflictingBooking != nil {
            if active.isEmpty {
                reservationConflict = "学校提示已有有效预约，但「我的预约」列表为空。"
                feedback = nil
            } else {
                conflictingBooking = nil
                reservationConflict = nil
            }
        }
        if let confirmedReservation, !active.contains(where: { $0.id == confirmedReservation.id }) {
            self.confirmedReservation = nil
            if feedback == "预约成功" { feedback = nil }
        }
        reconcileBookings(rows, user: user)
    }

    private func reconcileBookings(_ rows: [LibraryReservation], user: String) {
        let matches = pendingBookings.compactMap { key, pending -> (WriteKey, LibraryReservation)? in
            guard key == WriteKey(user: user, action: .reserve(pending.booking)) else { return nil }
            let records = rows.filter { !pending.existingIDs.contains($0.id) && $0.matches(pending.booking) }
            guard records.count == 1, let record = records.first else { return nil }
            return (key, record)
        }
        for (key, _) in matches { pendingBookings.removeValue(forKey: key) }
        if !matches.isEmpty { try? savePendingBookings() }
        if let match = matches.first(where: { $0.0 == activeReservationCheck }) ?? matches.first {
            confirmedReservation = match.1
            feedback = "预约成功"
        } else if feedback == nil, pendingBookings.contains(where: { key, pending in
            key == WriteKey(user: user, action: .reserve(pending.booking))
        }) {
            feedback = "结果待核对"
        }
    }

    private func loadPendingBookings() throws {
        guard let pendingStorageKey, !loadedPendingBookings else { return }
        pendingBookings = try LibrarySessionVault.read([WriteKey: PendingBooking].self, key: pendingStorageKey) ?? [:]
        loadedPendingBookings = true
    }

    private func savePendingBookings() throws {
        guard let pendingStorageKey else { return }
        if pendingBookings.isEmpty {
            try LibrarySessionVault.clear(key: pendingStorageKey)
        } else {
            try LibrarySessionVault.save(pendingBookings, key: pendingStorageKey)
        }
    }

    func loadHistory() async {
        guard isAuthorized, let session, !isWriting, !isLoadingHistory, canLoadMoreHistory else { return }
        let current = generation
        isLoadingHistory = true
        historyError = nil
        defer { if generation == current { isLoadingHistory = false } }
        do {
            let page = try await repository.history(session.token, page: historyPage)
            guard generation == current, isAuthorized, !Task.isCancelled else { return }
            var collected = history ?? []
            let seen = Set(collected.map(\.id))
            let new = page.records.filter { !seen.contains($0.id) }
            guard !new.isEmpty || collected.count >= page.total else { throw LibraryIssue.invalidResponse }
            collected += new
            history = collected
            canLoadMoreHistory = collected.count < page.total
            historyPage += 1
            recordsDidChange(user: session.user.id)
        } catch {
            guard generation == current, isAuthorized, !Task.isCancelled else { return }
            handleExpired(error)
            historyError = error.localizedDescription
        }
    }

    func perform(_ action: LibraryWrite) async {
        guard isAuthorized, let session, !isWriting else { return }
        if case .reserve = action {
            do { try loadPendingBookings() }
            catch {
                feedback = error.localizedDescription
                return
            }
        }
        let key = WriteKey(user: session.user.id, action: action)
        guard !attempted.contains(key), pendingBookings[key] == nil, conflictingBooking != key else {
            feedback = LibraryIssue.duplicateWrite.localizedDescription
            return
        }
        let currentSession = generation
        isWriting = true
        feedback = nil
        confirmedReservation = nil
        defer { isWriting = false }
        do {
            switch action {
            case .reserve(let expected):
                try await preflight(expected, session: session, generation: currentSession)
                guard let baseline = await readBaseline(session, generation: currentSession) else { return }
                try Task.checkCancellation()
                try await submitBooking(expected, key: key, baseline: baseline, session: session, generation: currentSession)
            case .cancel(let expected):
                guard expected.cancellable else { throw LibraryIssue.selectionChanged }
                let pages = max(1, historyPage - 1)
                let record = try await freshReservation(expected.id, session: session, pages: pages)
                guard generation == currentSession, record?.cancellable == true else {
                    throw LibraryIssue.selectionChanged
                }
                try Task.checkCancellation()
                attempted.insert(key)
                try await repository.cancel(session.token, reservation: expected.id)
                guard generation == currentSession, isAuthorized else { return }
                feedback = "已提交取消，等待学校确认"
                await readReservations(session)
                let refreshed = await reloadHistory(session)
                guard generation == currentSession else { return }
                if refreshed?.contains(where: { $0.id == expected.id && $0.status == "CANCEL" }) == true {
                    feedback = "已取消预约。"
                } else if pages > 1,
                          let confirmed = try? await freshReservation(expected.id, session: session, pages: pages),
                          generation == currentSession, confirmed.status == "CANCEL" {
                    feedback = "已取消预约。"
                }
            }
        } catch {
            guard generation == currentSession else { return }
            if (error as? LibraryIssue) != .writeUnknown { attempted.remove(key) }
            handleExpired(error)
            feedback = error.localizedDescription
            if case .cancel = action, generation == currentSession {
                await readReservations(session)
                await reloadHistory(session)
            }
        }
    }

    private func freshReservation(_ id: String, session: LibrarySession, pages: Int) async throws -> LibraryReservation? {
        let repository = self.repository
        let current = try await repository.reservations(session.token)
        if let match = current.first(where: { $0.id == id }) { return match }
        var checked = 0
        for number in 1...pages {
            try Task.checkCancellation()
            let page = try await repository.history(session.token, page: number)
            if let match = page.records.first(where: { $0.id == id }) { return match }
            checked += page.records.count
            if page.records.isEmpty || checked >= page.total { break }
        }
        return nil
    }

    /// Capture every record that exists before the write, from both the current
    /// and history lists, so verification can only accept a record created by
    /// this attempt.
    private func readBaseline(_ session: LibrarySession, generation: UUID) async -> [LibraryReservation]? {
        guard await readReservations(session) != nil, self.generation == generation else { return nil }
        guard await reloadHistory(session) != nil, self.generation == generation else { return nil }
        return combinedReservations
    }

    private func submitBooking(_ booking: LibraryBooking, key: WriteKey, baseline: [LibraryReservation],
                               session: LibrarySession, generation: UUID) async throws {
        pendingBookings[key] = PendingBooking(booking: booking, existingIDs: Set(baseline.map(\.id)))
        activeReservationCheck = key
        defer { activeReservationCheck = nil }
        do {
            try savePendingBookings()
            try await repository.reserve(session, booking: booking)
            guard self.generation == generation, isAuthorized else { return }
            feedback = "已提交，等待学校确认"
        } catch LibraryIssue.writeUnknown {
            guard self.generation == generation, isAuthorized else { return }
            feedback = "结果待核对"
        } catch LibraryIssue.rejected(let message) where Self.indicatesExistingReservation(message) {
            pendingBookings.removeValue(forKey: key)
            try? savePendingBookings()
            guard self.generation == generation, isAuthorized else { return }
            conflictingBooking = key
            feedback = message
            await readReservations(session)
            await reloadHistory(session)
            return
        } catch {
            pendingBookings.removeValue(forKey: key)
            try? savePendingBookings()
            throw error
        }

        var historyChecked = false
        for (index, delay) in verificationDelays.enumerated() {
            do { try await Task.sleep(for: delay) } catch { break }
            guard self.generation == generation else { return }
            await readReservations(session, timeout: 4)
            guard self.generation == generation else { return }
            if pendingBookings[key] == nil {
                clearSeat()
                return
            }
            if !historyChecked || index == verificationDelays.indices.last {
                historyChecked = true
                await reloadHistory(session)
                guard self.generation == generation else { return }
                if pendingBookings[key] == nil {
                    clearSeat()
                    return
                }
            }
        }
        if self.generation == generation { feedback = "结果待核对" }
    }

    private static func indicatesExistingReservation(_ message: String) -> Bool {
        (message.contains("已有") || message.contains("已经有") || message.contains("已存在") || message.contains("存在有效"))
            && (message.contains("预约") || message.contains("预订"))
    }

    private func preflight(_ expected: LibraryBooking, session: LibrarySession, generation: UUID) async throws {
        let repository = self.repository
        guard expected == booking else { throw LibraryIssue.selectionChanged }
        let fresh = try await repository.layout(session.token, room: expected.room.id, date: expected.date)
        guard fresh.seats.contains(where: { $0.id == expected.seat.id && $0.name == expected.seat.name && $0.selectable })
        else { throw LibraryIssue.selectionChanged }
        let starts = try await repository.startTimes(session.token, seat: expected.seat.id, date: expected.date)
        guard starts.contains(expected.start) else { throw LibraryIssue.selectionChanged }
        let ends = try await repository.endTimes(session.token, seat: expected.seat.id, date: expected.date, start: expected.start.id)
        guard ends.contains(expected.end) else { throw LibraryIssue.selectionChanged }
        let captcha = try await repository.requiresCaptcha(session.token)
        guard self.generation == generation, expected == booking else { throw LibraryIssue.selectionChanged }
        guard !captcha else { throw LibraryIssue.captchaRequired }
        try Task.checkCancellation()
    }

    private func clearSeat() {
        seat = nil
        startTimes = []
        endTimes = []
        start = nil
        end = nil
    }

    private func browse(_ request: (UUID) async throws -> Void) async {
        browserRequest = UUID()
        let id = browserRequest
        isLoading = true
        error = nil
        defer { if browserRequest == id { isLoading = false } }
        do {
            try await request(id)
        } catch {
            guard browserRequest == id, isAuthorized, !Task.isCancelled else { return }
            handleExpired(error)
            self.error = error.localizedDescription
        }
    }

    private func handleExpired(_ error: Error) {
        if (error as? LibraryIssue) == .signInRequired {
            invalidateSession()
            self.error = error.localizedDescription
        }
    }
}

private enum LibrarySessionVault {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.upcpocket.ios.library.libseat",
         kSecAttrAccount as String: key]
    }

    static func read<Value: Decodable>(_ type: Value.Type, key: String) throws -> Value? {
        var request = query(key)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = try? JSONDecoder().decode(type, from: data) else { throw LibraryIssue.storage }
        return value
    }

    static func save<Value: Encodable>(_ value: Value, key: String) throws {
        let query = query(key)
        let data = try JSONEncoder().encode(value)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(attributes) { _, new in new }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw LibraryIssue.storage }
        } else if status != errSecSuccess {
            throw LibraryIssue.storage
        }
    }

    static func clear(key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LibraryIssue.storage }
    }
}
