import Foundation
import UPCPocketKit

struct LibraryLogin {
    let complete: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<String, PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}

@MainActor protocol LibraryLoginService {
    func begin() async -> Result<LibraryLogin, PocketIssue>
}

@MainActor struct LibraryKitService: LibraryLoginService {
    func begin() async -> Result<LibraryLogin, PocketIssue> {
        let repo = UpcPocket.shared.createTangdaowanLoginRepository()
        do {
            let login = try await repo.beginLogin()
            return .success(LibraryLogin(complete: { credential, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeSavedLogin(login: login, username: credential.username,
                                                                   password: credential.password, authorization: gate)
                    guard let appToken = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    guard let value = appToken.takeIfCurrent() else { return .failure(.superseded) }
                    return .success(value)
                } catch { return .failure(.unexpected) }
            }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) }))
        } catch { return .failure(.unexpected) }
    }
}

struct LibraryWebAttempt: Equatable, Identifiable {
    let generation: UUID
    let id: UUID
    let username: String
}
