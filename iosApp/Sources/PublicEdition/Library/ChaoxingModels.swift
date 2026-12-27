import Foundation

enum ChaoxingSeatKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case seat
    case seatengine

    var id: String { rawValue }

    var campusLabel: String {
        switch self {
        case .seat: "古镇口东区"
        case .seatengine: "求是"
        }
    }

    var officialURL: URL? { nil }

    var hiddenSystem: String { "chaoxing-\(rawValue)" }

    var hiddenBuilding: String {
        switch self {
        case .seat: "guzhenkou-east"
        case .seatengine: "qiushi"
        }
    }
}

struct ChaoxingUser: Equatable, CustomStringConvertible, Sendable {
    let sno: String

    var description: String { "ChaoxingUser(sno=<redacted>)" }
}

struct ChaoxingSeatRoom: Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let floor: String
    let capacity: Int
    let usedCount: Int?
    let startMinute: Int
    let endMinute: Int
}

struct ChaoxingSeatRoomPage: Equatable, Sendable {
    let rooms: [ChaoxingSeatRoom]
    let totalRow: Int
    let totalPage: Int
}

struct ChaoxingSeatPlace: Equatable, Identifiable, Sendable {
    var id: String { seatNum }
    let seatNum: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let rotate: Double
}

struct ChaoxingSeatRoomDetail: Equatable, Sendable {
    let roomId: Int
    let name: String
    let capacity: Int
    let timeUnit: Int
    let startMinute: Int
    let endMinute: Int
    let places: [ChaoxingSeatPlace]
    let disabledSeatNums: Set<String>
    let seatRulesKnown: Bool
    let minDurationMinutes: Int?
    let maxDurationMinutes: Int?
    let closed: Bool
    let guardKnown: Bool
    let needVerify: Bool
    let verifyReason: String

    init(
        roomId: Int,
        name: String,
        capacity: Int,
        timeUnit: Int,
        startMinute: Int,
        endMinute: Int,
        places: [ChaoxingSeatPlace],
        disabledSeatNums: Set<String>,
        seatRulesKnown: Bool,
        minDurationMinutes: Int?,
        maxDurationMinutes: Int?,
        closed: Bool,
        guardKnown: Bool = false,
        needVerify: Bool = false,
        verifyReason: String = ""
    ) {
        self.roomId = roomId
        self.name = name
        self.capacity = capacity
        self.timeUnit = timeUnit
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.places = places
        self.disabledSeatNums = disabledSeatNums
        self.seatRulesKnown = seatRulesKnown
        self.minDurationMinutes = minDurationMinutes
        self.maxDurationMinutes = maxDurationMinutes
        self.closed = closed
        self.guardKnown = guardKnown
        self.needVerify = needVerify
        self.verifyReason = verifyReason
    }

    var hasCompleteSeats: Bool {
        seatRulesKnown &&
            capacity > 0 &&
            places.count == capacity &&
            Set(places.map(\.seatNum)).count == capacity
    }
}

struct ChaoxingTimeInterval: Equatable, Identifiable, Sendable {
    var id: String { "\(startMinute)-\(endMinute)" }
    let startMinute: Int
    let endMinute: Int
}

struct ChaoxingSelectSecrets: Equatable, Sendable {}

enum ChaoxingReservationResult: Equatable, Sendable {
    case success(seatNum: String, day: String)
    case rejected(String)
    case interactionRequired(String)
    case unknown(String)
}

enum ChaoxingError: Error, Equatable, Sendable {
    case sessionExpired
    case rateLimited
    case upstream(Int)
    case protocolError(String)
    case network
}
