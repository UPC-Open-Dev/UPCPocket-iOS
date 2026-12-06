import Foundation

struct ChaoxingSessionContext {
    let id: UUID
    let cookieHeader: String
    let accountRevision: Int
    let username: String
    let authorizationToken: SchoolAccountAuthorizationToken
}

struct ChaoxingQueryKey: Equatable {
    let sessionID: UUID?
    let kind: ChaoxingSeatKind
    let date: String
    let roomID: Int?
    let seatMode: ChaoxingModel.SeatMode
    let start: Int?
    let end: Int?
    let queryGeneration: Int
}

struct ChaoxingPendingScope: Hashable {
    let accountRevision: Int
    let kind: ChaoxingSeatKind
    let date: String
}

struct ChaoxingPendingSubmission: Equatable {
    let roomId: Int
    let roomName: String
    let seatNum: String
    let startMinute: Int
    let endMinute: Int
    let message: String
}
