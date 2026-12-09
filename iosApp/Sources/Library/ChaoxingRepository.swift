import Foundation

protocol ChaoxingClient: Sendable {
    func identity(cookieHeader: String) async throws -> ChaoxingUser
    func seatRooms(kind: ChaoxingSeatKind, cookieHeader: String, date: String) async throws -> ChaoxingSeatRoomPage
    func seatRoomDetail(kind: ChaoxingSeatKind, cookieHeader: String, roomId: Int, date: String) async throws -> ChaoxingSeatRoomDetail
    func usedSeatNums(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        startMinute: Int,
        endMinute: Int,
        date: String
    ) async throws -> Set<String>
    func usedTimes(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        seatNum: String,
        date: String
    ) async throws -> [ChaoxingTimeInterval]
    func submitReservation(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String,
        startMinute: Int,
        endMinute: Int,
        seatNum: String,
        beforePost: @Sendable () async -> Bool
    ) async throws -> ChaoxingReservationResult
}

struct LiveChaoxingRepository: ChaoxingClient {
    func identity(cookieHeader: String) async throws -> ChaoxingUser {
        throw PocketIssue.closedSource
    }

    func seatRooms(kind: ChaoxingSeatKind, cookieHeader: String, date: String) async throws -> ChaoxingSeatRoomPage {
        throw PocketIssue.closedSource
    }

    func seatRoomDetail(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String
    ) async throws -> ChaoxingSeatRoomDetail {
        throw PocketIssue.closedSource
    }

    func usedSeatNums(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        startMinute: Int,
        endMinute: Int,
        date: String
    ) async throws -> Set<String> {
        throw PocketIssue.closedSource
    }

    func usedTimes(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        seatNum: String,
        date: String
    ) async throws -> [ChaoxingTimeInterval] {
        throw PocketIssue.closedSource
    }

    func submitReservation(
        kind: ChaoxingSeatKind,
        cookieHeader: String,
        roomId: Int,
        date: String,
        startMinute: Int,
        endMinute: Int,
        seatNum: String,
        beforePost: @Sendable () async -> Bool
    ) async throws -> ChaoxingReservationResult {
        throw PocketIssue.closedSource
    }
}
