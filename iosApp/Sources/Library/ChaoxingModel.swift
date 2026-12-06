import Foundation
import Observation
import UPCPocketKit

struct ChaoxingLoginAttempt {
    let complete: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<String, PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}

@MainActor
protocol ChaoxingLoginService {
    func begin() async -> Result<ChaoxingLoginAttempt, PocketIssue>
}

@MainActor
struct ChaoxingKitLoginService: ChaoxingLoginService {
    func begin() async -> Result<ChaoxingLoginAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createChaoxingLoginRepository()
        do {
            let login = try await repo.beginLogin()
            return .success(ChaoxingLoginAttempt(
                complete: { credential, token in
                    guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                    do {
                        let result = try await repo.completeSavedLogin(
                            login: login,
                            username: credential.username,
                            password: credential.password,
                            authorization: gate
                        )
                        guard let sessionToken = result.value else {
                            return .failure(PocketIssue(sharedCode: result.error?.name))
                        }
                        guard let cookie = sessionToken.takeIfCurrent() else {
                            return .failure(.superseded)
                        }
                        return .success(cookie)
                    } catch {
                        return .failure(.unexpected)
                    }
                },
                cancel: { login.cancelRequests() },
                end: { try? await repo.end(login: login) }
            ))
        } catch {
            return .failure(.unexpected)
        }
    }
}

@MainActor
@Observable
final class ChaoxingModel {
    enum SeatMode: String, CaseIterable, Identifiable {
        case seat = "按座位选"
        case time = "按时段找"
        var id: String { rawValue }
    }

    private struct SessionContext: Equatable {
        let id: UUID
        let cookieHeader: String
        let accountRevision: Int
        let username: String
    }

    private struct QueryKey: Equatable {
        let sessionID: UUID?
        let kind: ChaoxingSeatKind
        let date: String
        let roomID: Int?
        let seatMode: SeatMode
        let start: Int?
        let end: Int?
        let queryGeneration: Int
    }

    private(set) var hasSession = false
    private(set) var authBusy = false
    private(set) var authIssue: String?
    private(set) var sessionExpired = false
    var webLoginPresented = false
    private(set) var webLoginInitialIssue: String?

    private(set) var kind: ChaoxingSeatKind = .seat
    private(set) var dates: [String]
    private(set) var selectedDate: String
    private(set) var rooms: [ChaoxingSeatRoom] = []
    private(set) var roomsBusy = false
    private(set) var roomsError: String?

    private(set) var detail: ChaoxingSeatRoomDetail?
    private(set) var detailBusy = false
    private(set) var detailError: String?
    private(set) var seatMode: SeatMode = .seat
    private(set) var selectedStart: Int?
    private(set) var selectedEnd: Int?
    private(set) var timeUnavailableReason: String?
    private(set) var usedSeats: Set<String> = []
    private(set) var usedSeatsLoaded = false
    private(set) var querying = false
    private(set) var queryGeneration = 0
    private(set) var selectedSeat: String?
    private(set) var selectedSeatUsedTimes: [ChaoxingTimeInterval] = []
    private(set) var usedTimesBusy = false
    private(set) var usedTimesError: String?

    private(set) var reserving = false
    private(set) var reservationMessage: String?
    private(set) var reservationSucceeded = false
    private(set) var reservationUnknown = false
    private(set) var interactionRequired = false

    @ObservationIgnored private let client: any ChaoxingClient
    @ObservationIgnored private let loginService: any ChaoxingLoginService
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private var session: SessionContext?
    @ObservationIgnored private var activeLoginAttempt: ChaoxingLoginAttempt?
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var roomGeneration = 0
    @ObservationIgnored private var usedTimesGeneration = 0

    init(
        client: any ChaoxingClient = LiveChaoxingRepository(),
        loginService: (any ChaoxingLoginService)? = nil,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.client = client
        self.loginService = loginService ?? ChaoxingKitLoginService()
        self.clock = clock
        let initialDates = ChaoxingSeatTimes.dateOptions(now: clock())
        self.dates = initialDates
        self.selectedDate = initialDates.first ?? ChaoxingSeatTimes.formatDate(clock())
    }

    var officialURL: URL { kind.officialURL }

    var candidatePlaces: [ChaoxingSeatPlace] {
        guard usedSeatsLoaded, let detail else { return [] }
        return detail.places.filter { !usedSeats.contains($0.seatNum) && !detail.disabledSeatNums.contains($0.seatNum) }
    }

    func validInterval(now: Date? = nil) -> Bool {
        guard let detail, let start = selectedStart, let end = selectedEnd else { return false }
        return ChaoxingSeatTimes.endOptions(detail: detail, start: start, date: selectedDate, now: now ?? clock())
            .contains(end)
    }

    func canConfirm(now: Date? = nil) -> Bool {
        guard let detail,
              validInterval(now: now),
              detail.hasCompleteSeats,
              !reserving,
              !querying,
              !reservationUnknown,
              !reservationSucceeded,
              usedSeatsLoaded,
              let seat = selectedSeat,
              !detail.disabledSeatNums.contains(seat),
              !usedSeats.contains(seat),
              detail.places.contains(where: { $0.seatNum == seat }) else {
            return false
        }
        return true
    }

    func open(initialKind: ChaoxingSeatKind) {
        let refreshedDates = ChaoxingSeatTimes.dateOptions(now: clock())
        dates = refreshedDates
        if !refreshedDates.contains(selectedDate), let first = refreshedDates.first {
            selectedDate = first
        }
        if kind != initialKind {
            kind = initialKind
            closeRoom()
            rooms = []
            roomsError = nil
        }
        if hasSession && rooms.isEmpty && !roomsBusy {
            Task { await loadRooms() }
        }
    }

    func handleAccountRevisionChange(_ revision: Int) {
        if let session, session.accountRevision != revision {
            signOut()
        }
    }

    func signOut() {
        activeLoginAttempt?.cancel()
        activeLoginAttempt = nil
        authBusy = false
        authIssue = nil
        webLoginPresented = false
        webLoginInitialIssue = nil
        session = nil
        hasSession = false
        sessionExpired = false
        listGeneration += 1
        closeRoom()
        rooms = []
        roomsBusy = false
        roomsError = nil
    }

    func beginWebLogin(account: SchoolAccountModel, initialIssue: String? = nil) {
        guard !account.isChanging, account.hasSavedAccount else {
            authIssue = "请先在设置中保存学校账号。"
            return
        }
        webLoginInitialIssue = initialIssue
        webLoginPresented = true
    }

    func dismissWebLogin() {
        webLoginPresented = false
        webLoginInitialIssue = nil
    }

    func signInWithSavedAccount(account: SchoolAccountModel) async {
        guard !authBusy, !account.isChanging else { return }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let saved = try account.credentialForLogin() else {
                authIssue = "请先在设置中保存学校账号。"
                return
            }
            credential = saved
        } catch {
            authIssue = "学校账号当前不可用，请到设置中核对。"
            return
        }
        guard let token = account.authorizationToken() else {
            authIssue = "账号状态已变更，请重试。"
            return
        }

        authBusy = true
        authIssue = nil
        sessionExpired = false

        let attempt: ChaoxingLoginAttempt
        switch await loginService.begin() {
        case .success(let value):
            attempt = value
        case .failure(let issue):
            authBusy = false
            authIssue = savedLoginMessage(issue)
            return
        }
        activeLoginAttempt = attempt
        defer {
            activeLoginAttempt = nil
            authBusy = false
            Task { await attempt.end() }
        }

        let cookieHeader: String
        switch await attempt.complete(credential, token) {
        case .success(let header):
            cookieHeader = header
        case .failure(.superseded):
            authIssue = "登录已被取消或账号已变更。"
            return
        case .failure(.authRequired):
            authIssue = savedLoginMessage(.authRequired)
            beginWebLogin(account: account)
            return
        case .failure(let issue):
            authIssue = savedLoginMessage(issue)
            return
        }

        guard account.revision == revision, !account.isChanging else {
            authIssue = "账号已变更，请重新登录。"
            return
        }
        if let issue = await verifyAndActivate(
            cookieHeader: cookieHeader,
            expectedUsername: credential.username,
            accountRevision: revision
        ) {
            authIssue = issue
        }
    }

    func completeWebLogin(cookieHeader: String, account: SchoolAccountModel) async -> String? {
        guard !account.isChanging else { return "账号正在变更中，请稍后重试。" }
        let revision = account.revision
        let balanceAccount: SchoolAccountModel.BalanceAccount
        do {
            guard let saved = try account.balanceAccount() else {
                return "没有可用的已保存学校账号。"
            }
            balanceAccount = saved
        } catch {
            return "账号状态不可用，请返回设置核对。"
        }

        let issue = await verifyAndActivate(
            cookieHeader: cookieHeader,
            expectedUsername: balanceAccount.studentId,
            accountRevision: revision
        )
        if issue == nil {
            webLoginPresented = false
            webLoginInitialIssue = nil
        }
        return issue
    }

    private func verifyAndActivate(
        cookieHeader: String,
        expectedUsername: String,
        accountRevision: Int
    ) async -> String? {
        guard ChaoxingLoginPolicy.hasSessionCookie(cookieHeader) else {
            return "登录后未取得有效座位会话。"
        }
        do {
            let user = try await client.identity(cookieHeader: cookieHeader)
            let actual = user.sno.trimmingCharacters(in: .whitespacesAndNewlines)
            let expected = expectedUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !actual.isEmpty, actual == expected else {
                return "登录账号与本机保存账号不一致，已拒绝。"
            }
            session = SessionContext(
                id: UUID(),
                cookieHeader: cookieHeader,
                accountRevision: accountRevision,
                username: expected
            )
            hasSession = true
            authIssue = nil
            sessionExpired = false
            rooms = []
            roomsError = nil
            closeRoom()
            await loadRooms()
            return nil
        } catch ChaoxingError.sessionExpired {
            return "登录未生效或会话已过期，请重试。"
        } catch ChaoxingError.rateLimited {
            return "请求过于频繁，请稍后重试。"
        } catch ChaoxingError.network {
            return "无法连接超星服务，请检查网络后重试。"
        } catch {
            return "核验超星身份失败，请改用网页登录或稍后重试。"
        }
    }

    func selectKind(_ next: ChaoxingSeatKind) {
        guard kind != next else { return }
        kind = next
        closeRoom()
        rooms = []
        roomsError = nil
        if hasSession { Task { await loadRooms() } }
    }

    func selectDate(_ next: String) {
        guard dates.contains(next), selectedDate != next else { return }
        selectedDate = next
        closeRoom()
        rooms = []
        roomsError = nil
        if hasSession { Task { await loadRooms() } }
    }

    func loadRooms() async {
        guard let activeSession = session else { return }
        let targetKind = kind
        let targetDate = selectedDate
        listGeneration += 1
        let requestGen = listGeneration
        roomsBusy = true
        roomsError = nil
        sessionExpired = false

        func isCurrent() -> Bool {
            requestGen == listGeneration &&
                session?.id == activeSession.id &&
                kind == targetKind &&
                selectedDate == targetDate
        }

        do {
            let page = try await client.seatRooms(
                kind: targetKind,
                cookieHeader: activeSession.cookieHeader,
                date: targetDate
            )
            guard isCurrent() else { return }
            roomsBusy = false
            rooms = page.rooms
            roomsError = page.rooms.isEmpty ? "没有区域数据" : nil
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            guard isCurrent() else { return }
            expireSession()
        } catch ChaoxingError.rateLimited {
            guard isCurrent() else { return }
            roomsBusy = false
            roomsError = "请求过于频繁，请稍后重试。"
        } catch {
            guard isCurrent() else { return }
            roomsBusy = false
            roomsError = "区域读取失败，请重试。"
        }
    }

    func openRoom(_ room: ChaoxingSeatRoom) async {
        guard let activeSession = session else { return }
        let targetKind = kind
        let targetDate = selectedDate
        roomGeneration += 1
        let requestGen = roomGeneration
        resetDetailState()
        detailBusy = true

        func isCurrent() -> Bool {
            requestGen == roomGeneration &&
                session?.id == activeSession.id &&
                kind == targetKind &&
                selectedDate == targetDate
        }

        do {
            let loadedDetail = try await client.seatRoomDetail(
                kind: targetKind,
                cookieHeader: activeSession.cookieHeader,
                roomId: room.id,
                date: targetDate
            )
            guard isCurrent() else { return }
            detail = loadedDetail
            detailBusy = false
            applyLegalTimes()
            if seatMode == .seat {
                await queryUsedSeats()
            }
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            guard isCurrent() else { return }
            expireSession()
        } catch {
            guard isCurrent() else { return }
            detailBusy = false
            detailError = "座位图读取失败，请重试。"
        }
    }

    func closeRoom() {
        roomGeneration += 1
        queryGeneration += 1
        usedTimesGeneration += 1
        resetDetailState()
    }

    func setSeatMode(_ mode: SeatMode) {
        guard seatMode != mode else { return }
        seatMode = mode
        invalidateQuery()
        applyLegalTimes()
        if mode == .seat {
            Task { await queryUsedSeats() }
        }
    }

    func selectStart(_ start: Int) {
        guard let detail else { return }
        let options = ChaoxingSeatTimes.startOptions(detail: detail, date: selectedDate, now: clock())
        guard options.contains(start) else { return }
        selectedStart = start
        invalidateQuery()
        applyLegalTimes()
        if seatMode == .seat {
            Task { await queryUsedSeats() }
        }
    }

    func selectEnd(_ end: Int) {
        guard let detail, let start = selectedStart else { return }
        let options = ChaoxingSeatTimes.endOptions(detail: detail, start: start, date: selectedDate, now: clock())
        guard options.contains(end) else { return }
        selectedEnd = end
        invalidateQuery()
        if seatMode == .seat {
            Task { await queryUsedSeats() }
        }
    }

    func searchSeats() async {
        guard !querying else { return }
        await queryUsedSeats()
    }

    func queryUsedSeats() async {
        guard validInterval(), let detail, let start = selectedStart, let end = selectedEnd else {
            invalidateQuery()
            applyLegalTimes()
            return
        }
        invalidateQuery()
        querying = true
        let key = currentKey()

        do {
            guard let activeSession = session, detail.hasCompleteSeats, !detail.closed else {
                throw ChaoxingError.protocolError("座位集合不完整")
            }
            let used = try await client.usedSeatNums(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: detail.roomId,
                startMinute: start,
                endMinute: end,
                date: key.date
            )
            let validNums = Set(detail.places.map(\.seatNum))
            guard used.isSubset(of: validNums) else {
                throw ChaoxingError.protocolError("座位集合已变化")
            }
            guard currentKey() == key else { return }
            usedSeats = used
            usedSeatsLoaded = true
            querying = false
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if currentKey() == key { expireSession() }
        } catch {
            if currentKey() == key {
                querying = false
                usedSeatsLoaded = false
                detailError = "查询失败，请重试。"
            }
        }
    }

    func selectSeat(_ seatNum: String) {
        guard hasSession,
              !reserving,
              !reservationSucceeded,
              usedSeatsLoaded,
              !querying,
              let detail,
              !detail.disabledSeatNums.contains(seatNum),
              !usedSeats.contains(seatNum),
              detail.places.contains(where: { $0.seatNum == seatNum }) else {
            return
        }
        selectedSeat = selectedSeat == seatNum ? nil : seatNum
        reservationMessage = nil
        reservationUnknown = false
        interactionRequired = false
        selectedSeatUsedTimes = []
        usedTimesError = nil
        usedTimesGeneration += 1
        if let target = selectedSeat {
            Task { await loadUsedTimes(for: target, roomID: detail.roomId) }
        }
    }

    func clearReservationMessage() {
        reservationMessage = nil
    }

    func reserveSelected() async {
        let key = currentKey()
        guard let activeSession = session,
              let roomDetail = detail,
              let start = selectedStart,
              let end = selectedEnd,
              let seat = selectedSeat,
              canConfirm(),
              currentKey() == key else {
            return
        }

        reserving = true
        reservationMessage = nil
        var postStarted = false

        func selectionStillMatches() -> Bool {
            currentKey() == key &&
                selectedSeat == seat &&
                validInterval()
        }

        do {
            let freshDetail = try await client.seatRoomDetail(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                date: key.date
            )
            guard selectionStillMatches(),
                  canConfirmAfterPreflight(freshDetail, seatNum: seat) else {
                if currentKey() == key {
                    reserving = false
                    selectedSeat = nil
                    reservationMessage = "座位或时间规则已变化，请重新选择。"
                }
                return
            }

            let freshUsed = try await client.usedSeatNums(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                startMinute: start,
                endMinute: end,
                date: key.date
            )
            guard selectionStillMatches() else {
                if currentKey() == key { reserving = false }
                return
            }
            let validNums = Set(freshDetail.places.map(\.seatNum))
            guard freshUsed.isSubset(of: validNums) else {
                throw ChaoxingError.protocolError("座位集合已变化")
            }
            if freshUsed.contains(seat) {
                detail = freshDetail
                usedSeats = freshUsed
                reserving = false
                selectedSeat = nil
                reservationMessage = "座位状态已变化，请重新选择。"
                return
            }

            detail = freshDetail
            let outcome = try await client.submitReservation(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                date: key.date,
                startMinute: start,
                endMinute: end,
                seatNum: seat,
                beforePost: { @MainActor in
                    let ok = self.session?.id == activeSession.id &&
                        self.currentKey() == key &&
                        self.selectedSeat == seat &&
                        self.validInterval()
                    if ok { postStarted = true }
                    return ok
                }
            )
            guard currentKey() == key, selectedSeat == seat else { return }
            reserving = false
            switch outcome {
            case .success:
                reservationSucceeded = true
                reservationUnknown = false
                interactionRequired = false
                reservationMessage = "预约成功，请按时到馆签到。"
            case .rejected(let message):
                reservationSucceeded = false
                reservationUnknown = false
                interactionRequired = false
                reservationMessage = message
            case .unknown(let message):
                reservationUnknown = true
                reservationSucceeded = false
                interactionRequired = false
                reservationMessage = message
            case .interactionRequired(let message):
                interactionRequired = true
                reservationSucceeded = false
                reservationUnknown = false
                reservationMessage = message
            }
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if currentKey() == key { expireSession() }
        } catch {
            guard currentKey() == key else { return }
            reserving = false
            reservationUnknown = postStarted
            reservationMessage = postStarted
                ? ChaoxingSeatTimes.unknownSubmissionMessage
                : "提交前检查失败，未提交，请重试。"
        }
    }

    private func loadUsedTimes(for seatNum: String, roomID: Int) async {
        guard let activeSession = session else { return }
        let key = currentKey()
        let gen = usedTimesGeneration
        usedTimesBusy = true
        usedTimesError = nil
        do {
            let intervals = try await client.usedTimes(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomID,
                seatNum: seatNum,
                date: key.date
            )
            guard gen == usedTimesGeneration,
                  currentKey() == key,
                  selectedSeat == seatNum else { return }
            selectedSeatUsedTimes = intervals
            usedTimesBusy = false
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if gen == usedTimesGeneration && currentKey() == key { expireSession() }
        } catch {
            guard gen == usedTimesGeneration,
                  currentKey() == key,
                  selectedSeat == seatNum else { return }
            usedTimesBusy = false
            usedTimesError = "已占时段读取失败"
        }
    }

    private func currentKey() -> QueryKey {
        QueryKey(
            sessionID: session?.id,
            kind: kind,
            date: selectedDate,
            roomID: detail?.roomId,
            seatMode: seatMode,
            start: selectedStart,
            end: selectedEnd,
            queryGeneration: queryGeneration
        )
    }

    private func resetDetailState() {
        detail = nil
        detailBusy = false
        detailError = nil
        seatMode = .seat
        selectedStart = nil
        selectedEnd = nil
        timeUnavailableReason = nil
        usedSeats = []
        usedSeatsLoaded = false
        querying = false
        selectedSeat = nil
        selectedSeatUsedTimes = []
        usedTimesBusy = false
        usedTimesError = nil
        reserving = false
        reservationMessage = nil
        reservationSucceeded = false
        reservationUnknown = false
        interactionRequired = false
    }

    private func invalidateQuery() {
        queryGeneration += 1
        usedTimesGeneration += 1
        selectedSeat = nil
        selectedSeatUsedTimes = []
        usedTimesBusy = false
        usedTimesError = nil
        usedSeats = []
        usedSeatsLoaded = false
        querying = false
        detailError = nil
        reserving = false
        reservationMessage = nil
        reservationSucceeded = false
        reservationUnknown = false
        interactionRequired = false
    }

    private func applyLegalTimes() {
        guard let detail else { return }
        let now = clock()
        let starts = ChaoxingSeatTimes.startOptions(detail: detail, date: selectedDate, now: now)
        let start = selectedStart.flatMap { starts.contains($0) ? $0 : nil } ?? starts.first
        let ends = start.map { ChaoxingSeatTimes.endOptions(detail: detail, start: $0, date: selectedDate, now: now) } ?? []
        selectedStart = start
        selectedEnd = selectedEnd.flatMap { ends.contains($0) ? $0 : nil } ?? ends.first
        timeUnavailableReason = ChaoxingSeatTimes.timeUnavailableReason(detail: detail, date: selectedDate, now: now)
    }

    private func canConfirmAfterPreflight(_ freshDetail: ChaoxingSeatRoomDetail, seatNum: String) -> Bool {
        let now = clock()
        guard let start = selectedStart, let end = selectedEnd,
              ChaoxingSeatTimes.endOptions(detail: freshDetail, start: start, date: selectedDate, now: now).contains(end),
              freshDetail.hasCompleteSeats,
              !freshDetail.disabledSeatNums.contains(seatNum),
              freshDetail.places.contains(where: { $0.seatNum == seatNum }) else {
            return false
        }
        return true
    }

    private func expireSession() {
        session = nil
        hasSession = false
        authBusy = false
        sessionExpired = true
        authIssue = "超星会话已过期，请重新登录。"
        roomsBusy = false
        rooms = []
        closeRoom()
    }

    private func savedLoginMessage(_ issue: PocketIssue) -> String {
        switch issue {
        case .invalidInput: "请先在设置中保存正确的账号和密码。"
        case .authRequired: "需要完成验证码或网页登录，请使用网页登录。"
        case .superseded: "登录已被取消或账号已变更。"
        case .network: "无法连接学校服务，请检查网络后重试。"
        case .timeout: "学校服务响应超时，请稍后重试。"
        case .upstream: "学校服务暂时不可用，请稍后重试。"
        default: issue.detail
        }
    }
}
