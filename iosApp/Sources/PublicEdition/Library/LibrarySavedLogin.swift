import Foundation

struct LibraryLogin {
    let complete: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<String, PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}

@MainActor protocol LibraryLoginService {
    func begin() async -> Result<LibraryLogin, PocketIssue>
}

@MainActor struct LibraryKitService: LibraryLoginService {
    func begin() async -> Result<LibraryLogin, PocketIssue> { .failure(.closedSource) }
}

struct LibraryWebAttempt: Equatable, Identifiable {
    let generation: UUID
    let id: UUID
    let username: String
}
