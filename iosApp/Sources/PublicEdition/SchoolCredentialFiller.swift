import Foundation

@MainActor
final class SchoolCredentialFiller {
    var canFill: Bool { false }

    func fill(username: String, password: String) async -> Bool { false }
}
