import Foundation

enum ChaoxingProtocol {
    static func parseIdentity(html: String) throws -> ChaoxingUser {
        throw PocketIssue.closedSource
    }

    static func parseSeatRooms(body: String, kind _: ChaoxingSeatKind, date: String) throws -> ChaoxingSeatRoomPage {
        throw PocketIssue.closedSource
    }

    static func parseSeatRoomDetail(
        body: String,
        date: String,
        expectedRoomId: Int
    ) throws -> ChaoxingSeatRoomDetail {
        throw PocketIssue.closedSource
    }

    static func parseSeatPlaces(body: String) throws -> [ChaoxingSeatPlace] {
        throw PocketIssue.closedSource
    }

    static func parseUsedSeatNums(body: String) throws -> Set<String> {
        throw PocketIssue.closedSource
    }

    static func parseUsedTimes(body: String) throws -> [ChaoxingTimeInterval] {
        throw PocketIssue.closedSource
    }
}

enum ChaoxingReservationProtocol {
    static func parseSelectPage(html: String) throws -> ChaoxingSelectSecrets {
        throw PocketIssue.closedSource
    }
}
