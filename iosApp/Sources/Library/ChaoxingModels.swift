import Foundation

enum ChaoxingSeatKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case seat
    case seatengine

    var id: String { rawValue }
    var api: String { rawValue }

    var campusLabel: String {
        switch self {
        case .seat: "古镇口东区"
        case .seatengine: "求是"
        }
    }

    var officialURL: URL {
        switch self {
        case .seat: LibraryBranch.guzhenkouEast.reservationURL
        case .seatengine: LibraryBranch.qiushi.reservationURL
        }
    }

    var hiddenSystem: String { "chaoxing-\(api)" }

    var hiddenBuilding: String {
        switch self {
        case .seat: "e32f8fbde51f9dba:4197453"
        case .seatengine: "e32f8fbde51f9dba:4258"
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

struct ChaoxingSelectSecrets: Equatable, Sendable {
    let submitEnc: String
    let wfwEngineEnc: String
    let riskCheckRequired: Bool
}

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
