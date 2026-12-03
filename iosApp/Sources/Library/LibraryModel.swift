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
    let enabled: Bool
    private(set) var user: LibraryUser?
    private(set) var rememberedAccount: LibraryUser?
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

    @ObservationIgnored private let repository: any LibraryServing
    @ObservationIgnored private var session: LibrarySession?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var browserRequest = UUID()
    @ObservationIgnored private var reservationRequest = UUID()
    @ObservationIgnored private var historyPage = 1
    @ObservationIgnored private var attempted: Set<WriteKey> = []
    @ObservationIgnored private var didRestore = false

    private enum WriteKey: Hashable {
        case book(user: String, seat: String, date: String, start: String, end: String)
        case cancel(user: String, reservation: String)

        init(user: String, action: LibraryWrite) {
            switch action {
            case .reserve(let booking):
                self = .book(user: user, seat: booking.seat.id, date: booking.date, start: booking.start.id, end: booking.end.id)
            case .cancel(let reservation):
                self = .cancel(user: user, reservation: reservation.id)
            }
        }
    }

    init(enabled: Bool = CampusAccess.build.library, repository: (any LibraryServing)? = nil) {
        self.enabled = enabled
        self.repository = repository ?? LibraryRepository(enabled: enabled)
    }

    var booking: LibraryBooking? {
        guard let room, let date, let seat, let start, let end else { return nil }
        return LibraryBooking(room: room, date: date, seat: seat, start: start, end: end)
    }

    func restore() async {
        guard enabled, !didRestore else { return }
        didRestore = true
        do {
            guard let stored = try LibrarySessionVault.read() else { return }
            rememberedAccount = stored.user
            try await establish(stored.token, alreadySeatToken: true, remember: true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func signIn(token: String, alreadySeatToken: Bool, remember: Bool) async throws {
        try await establish(token, alreadySeatToken: alreadySeatToken, remember: remember)
    }

    private func establish(_ token: String, alreadySeatToken: Bool, remember: Bool) async throws {
        guard enabled else { throw LibraryIssue.disabled }
        guard !isSigningIn, !isWriting else { throw LibraryIssue.selectionChanged }
        isSigningIn = true
        defer { isSigningIn = false }
        error = nil
        let before = generation
        let verified = try await repository.authenticate(token, alreadySeatToken: alreadySeatToken)
        guard generation == before else { throw LibraryIssue.selectionChanged }
        if let rememberedAccount,
           (rememberedAccount.id != verified.user.id || rememberedAccount.username != verified.user.username) {
            throw LibraryIssue.accountChanged
        }
        if remember {
            try LibrarySessionVault.save(verified)
            rememberedAccount = verified.user
        } else if rememberedAccount != nil {
            try LibrarySessionVault.clear()
            rememberedAccount = nil
        }
        invalidateSession()
        error = nil
        session = verified
        user = verified.user
    }

    func signOut() {
        guard !isWriting else { return }
        invalidateSession()
        reservationError = nil
        do {
            try LibrarySessionVault.clear()
            rememberedAccount = nil
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func invalidateSession() {
        generation = UUID()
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
        guard let session else { return }
        await browse { request in
            let value = try await self.repository.filters(session.token)
            guard self.browserRequest == request else { return }
            self.filters = value
            self.building = value.buildings.first
            self.date = value.dates.first
        }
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
        guard let session, let building, let date else { return }
        rooms = nil
        room = nil
        layout = nil
        clearSeat()
        await browse { request in
            let result = try await self.repository.rooms(session.token, building: building.id, date: date)
            guard self.browserRequest == request else { return }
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
            guard self.browserRequest == request else { return }
            self.layout = result
        }
    }

    func selectSeat(_ choice: LibrarySeat) async {
        guard !isWriting, choice.selectable, layout?.seats.contains(choice) == true, let session, let date else { return }
        clearSeat()
        seat = choice
        await browse { request in
            let result = try await self.repository.startTimes(session.token, seat: choice.id, date: date)
            guard self.browserRequest == request else { return }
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
            guard self.browserRequest == request else { return }
            self.endTimes = result
        }
    }

    func chooseEnd(_ choice: LibraryTime) {
        guard !isWriting, endTimes.contains(choice) else { return }
        end = choice
    }

    func refreshReservations(replacePending: Bool = false) async {
        guard let session, replacePending || !isLoadingReservations else { return }
        reservationRequest = UUID()
        let request = reservationRequest
        isLoadingReservations = true
        reservationError = nil
        defer { if reservationRequest == request { isLoadingReservations = false } }
        do {
            let rows = try await repository.reservations(session.token)
            guard reservationRequest == request else { return }
            reservations = rows
        } catch {
            guard reservationRequest == request else { return }
            handleExpired(error)
            reservationError = error.localizedDescription
        }
    }

    func loadHistory() async {
        guard let session, !isLoadingHistory, canLoadMoreHistory else { return }
        let current = generation
        isLoadingHistory = true
        historyError = nil
        defer { if generation == current { isLoadingHistory = false } }
        do {
            let page = try await repository.history(session.token, page: historyPage)
            guard generation == current else { return }
            var collected = history ?? []
            let seen = Set(collected.map(\.id))
            let new = page.records.filter { !seen.contains($0.id) }
            guard !new.isEmpty || collected.count >= page.total else { throw LibraryIssue.invalidResponse }
            collected += new
            history = collected
            canLoadMoreHistory = collected.count < page.total
            historyPage += 1
        } catch {
            guard generation == current else { return }
            handleExpired(error)
            historyError = error.localizedDescription
        }
    }

    func perform(_ action: LibraryWrite) async {
        guard enabled, let session, !isWriting else { return }
        let key = WriteKey(user: session.user.id, action: action)
        guard !attempted.contains(key) else {
            feedback = LibraryIssue.duplicateWrite.localizedDescription
            return
        }
        let currentSession = generation
        isWriting = true
        feedback = nil
        defer { isWriting = false }
        do {
            switch action {
            case .reserve(let expected):
                try await preflight(expected, session: session, generation: currentSession)
                attempted.insert(key)
                try await repository.reserve(session, booking: expected)
                attempted.remove(key)
                feedback = "预约成功。"
                clearSeat()
            case .cancel(let expected):
                let current = try await repository.reservations(session.token)
                guard generation == currentSession, expected.cancellable, current.contains(expected) else {
                    throw LibraryIssue.selectionChanged
                }
                attempted.insert(key)
                try await repository.cancel(session.token, reservation: expected.id)
                attempted.remove(key)
                feedback = "已取消预约。"
            }
        } catch {
            // A missing or malformed response after sending a write is ambiguous. Keep the
            // original attempt blocked and reconcile the official list without sending it again.
            if (error as? LibraryIssue) != .writeUnknown { attempted.remove(key) }
            handleExpired(error)
            feedback = error.localizedDescription
        }
        await refreshReservations(replacePending: true)
    }

    private func preflight(_ expected: LibraryBooking, session: LibrarySession, generation: UUID) async throws {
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
            guard browserRequest == id, !Task.isCancelled else { return }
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
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.upcpocket.ios.library.libseat",
         kSecAttrAccount as String: "verified-session"]
    }

    static func read() throws -> LibrarySession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let session = try? JSONDecoder().decode(LibrarySession.self, from: data) else { throw LibraryIssue.storage }
        return session
    }

    static func save(_ session: LibrarySession) throws {
        let data = try JSONEncoder().encode(session)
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

    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LibraryIssue.storage }
    }
}
