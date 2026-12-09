import Foundation

enum LibraryIssue: LocalizedError, Equatable {
    case signInRequired, accountChanged, invalidResponse, unavailable, selectionChanged
    case captchaRequired, writeUnknown, duplicateWrite, storage
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .signInRequired: "图书馆登录已失效，请重新登录。"
        case .accountChanged: "图书馆登录与已保存的学校账号不一致，请使用本人账号。"
        case .invalidResponse: "无法确认图书馆返回的数据。"
        case .unavailable: "暂时无法连接图书馆座位系统。"
        case .selectionChanged: "座位或时段已变化，请重新选座。"
        case .captchaRequired: "本次预约需要图书馆验证码，尚未提交。"
        case .writeUnknown: "学校没有返回可确认的操作结果。请先刷新「我的预约」核对。"
        case .duplicateWrite: "这项操作的结果尚未确认，请先核对「我的预约」。"
        case .storage: "无法访问钥匙串中的图书馆会话。"
        case .rejected(let message): message
        }
    }
}

struct LibraryUser: Codable, Equatable {
    let id: String
    let username: String
    let name: String
}

struct LibrarySession: Codable, Equatable {
    let user: LibraryUser
    let token: String
}

struct LibraryBuilding: Identifiable, Hashable {
    let id: String
    let name: String
}

struct LibraryFilters {
    let dates: [String]
    let buildings: [LibraryBuilding]
}

struct LibraryRoom: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let floor: Int?
}

struct LibrarySeat: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let row: Int
    let column: Int
    let enabled: Bool
    let campusOnly: Bool
    let status: String

    var selectable: Bool { enabled && !campusOnly && ["FREE", "YESSELECT"].contains(status) }
    var statusLabel: String {
        switch status {
        case "FREE", "YESSELECT": selectable ? "可选" : "不可选"
        case "BOOKED": "已预约"
        case "IN_USE": "使用中"
        case "AWAY": "暂离"
        default: "不可选"
        }
    }
}

struct LibraryLayout {
    let rows: Int
    let columns: Int
    let seats: [LibrarySeat]
}

struct LibraryTime: Identifiable, Hashable, Codable {
    let id: String
    let label: String
}

struct LibraryReservation: Identifiable, Hashable {
    let id: String
    let date: String
    let begin: String
    let end: String
    let location: String
    let status: String

    let seatID: String?
    let roomID: String?
    let roomName: String?
    let seatName: String?

    var isActive: Bool { ["RESERVE", "CHECK_IN", "AWAY"].contains(status) }

    func matches(_ booking: LibraryBooking) -> Bool {
        guard isActive, date == booking.date else { return false }
        let recordEnd = Self.minutes(end) ?? Int(end)
        let expectedEnd = Self.minutes(booking.end.label) ?? Int(booking.end.id)
        guard let recordEnd, let expectedEnd, recordEnd >= 0, recordEnd == expectedEnd else { return false }
        let recordStart = Self.minutes(begin) ?? Int(begin)
        let expectedStart = Self.minutes(booking.start.label) ?? Int(booking.start.id)
        if let expectedStart, expectedStart >= 0 {
            guard recordStart == expectedStart else { return false }
        } else {
            // `-1`/`现在` is resolved by the school at submit time, so the stored
            // record starts at the actual clock time instead of the selector id.
            guard Self.isImmediate(booking.start) else { return false }
        }
        if let roomID, roomID != booking.room.id { return false }
        if let seatID { return seatID == booking.seat.id }
        if let recordSeat = seatName {
            guard Self.normalizedLocation(recordSeat) == Self.normalizedLocation(booking.seat.name) else { return false }
            if let roomName { return Self.normalizedLocation(roomName) == Self.normalizedLocation(booking.room.name) }
            return true
        }

        // Older records may only carry the composed location text.
        return Self.location(location, matches: booking)
    }

    private static func isImmediate(_ time: LibraryTime) -> Bool {
        time.id == "-1" || time.id.lowercased() == "now" || time.label == "现在"
    }

    private static func normalizedLocation(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .filter { !$0.isWhitespace }
            .lowercased()
    }

    /// Match the seat name as the trailing token of the location and accept an
    /// optional room/building prefix before it, so `A01`, `示例阅览室 A01` and
    /// `唐岛湾 示例阅览室-A01` match while `A010` or `A01-` do not.
    private static func location(_ value: String, matches booking: LibraryBooking) -> Bool {
        let place = normalizedLocation(value)
        let room = normalizedLocation(booking.room.name)
        let seat = normalizedLocation(booking.seat.name)
        guard !place.isEmpty, !seat.isEmpty,
              let range = place.range(of: seat, options: .backwards),
              range.upperBound == place.endIndex else { return false }
        let prefix = place[..<range.lowerBound]
        if prefix.isEmpty { return true }
        let separators = CharacterSet(charactersIn: "-–—·,，/：:_")
        let trimmed = prefix.trimmingCharacters(in: separators)
        return !room.isEmpty && !trimmed.isEmpty && trimmed.hasSuffix(room)
    }

    private static func minutes(_ time: String) -> Int? {
        let parts = time.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || (parts.count == 3 && parts[2] == "00"),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<60).contains(minute),
              (0..<24).contains(hour) || (hour == 24 && minute == 0) else { return nil }
        return hour * 60 + minute
    }

    var cancellable: Bool { status == "RESERVE" }
    var statusLabel: String {
        switch status {
        case "RESERVE": "已预约"
        case "CHECK_IN": "履约中"
        case "AWAY": "暂离"
        case "COMPLETE": "已履约"
        case "INCOMPLETE": "早退"
        case "MISS": "失约"
        case "CANCEL": "已取消"
        case "STOP": "结束使用"
        default: "待学校确认"
        }
    }
}

struct LibraryHistoryPage {
    let records: [LibraryReservation]
    let total: Int
}

struct LibraryBooking: Hashable, Codable {
    let room: LibraryRoom
    let date: String
    let seat: LibrarySeat
    let start: LibraryTime
    let end: LibraryTime
}


@MainActor
struct LibraryRepository {
    func scoped(account: SchoolAccountAuthorizationToken, page: SchoolAccountAuthorizationToken) -> Self { self }

    func authenticate(_ token: String, alreadySeatToken: Bool) async throws -> LibrarySession {
        throw PocketIssue.closedSource
    }

    func filters(_ token: String) async throws -> LibraryFilters {
        throw PocketIssue.closedSource
    }

    func rooms(_ token: String, building: String, date: String) async throws -> [LibraryRoom] {
        throw PocketIssue.closedSource
    }

    func layout(_ token: String, room: String, date: String) async throws -> LibraryLayout {
        throw PocketIssue.closedSource
    }

    static func parseLayout(_ data: Any) throws -> LibraryLayout {
        throw PocketIssue.closedSource
    }

    func startTimes(_ token: String, seat: String, date: String) async throws -> [LibraryTime] {
        throw PocketIssue.closedSource
    }

    func endTimes(_ token: String, seat: String, date: String, start: String) async throws -> [LibraryTime] {
        throw PocketIssue.closedSource
    }

    func reservations(_ token: String, timeout: TimeInterval = 20) async throws -> [LibraryReservation] {
        throw PocketIssue.closedSource
    }

    func history(_ token: String, page: Int) async throws -> LibraryHistoryPage {
        throw PocketIssue.closedSource
    }

    static func parseHistory(_ body: Any, size: Int = 50) throws -> LibraryHistoryPage {
        throw PocketIssue.closedSource
    }

    func requiresCaptcha(_ token: String) async throws -> Bool {
        throw PocketIssue.closedSource
    }

    func reserve(_ session: LibrarySession, booking: LibraryBooking) async throws {
        throw PocketIssue.closedSource
    }

    func cancel(_ token: String, reservation: String) async throws {
        throw PocketIssue.closedSource
    }

    static func parseEnvelope(_ bytes: Data, write: Bool, requiresData: Bool = false, requireExplicitSuccess: Bool = false) throws -> Any {
        throw PocketIssue.closedSource
    }
}
