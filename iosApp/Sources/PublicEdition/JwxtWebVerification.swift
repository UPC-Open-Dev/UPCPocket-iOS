import SwiftUI

enum JwxtWebPolicy {
    static func callback(_ url: URL, method: String, mainFrame: Bool) -> Bool { false }
    static func allowsCAS(_ url: URL) -> Bool { false }
}

struct JwxtVerificationSheet: View {
    let url: URL
    let allows: @MainActor (String) -> Bool
    let isCallback: @MainActor (String) -> Bool
    let onCancel: @MainActor () -> Void
    let onCallback: @MainActor (String) -> Void

    var body: some View {
        EmptyView()
    }
}
