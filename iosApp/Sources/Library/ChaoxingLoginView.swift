import SwiftUI

enum ChaoxingLoginPolicy {
    static func isAllowedLoginURL(_ url: URL) -> Bool { false }
    static func hasSessionCookie(_ header: String) -> Bool { false }
}

struct ChaoxingLoginSheet: View {
    let entryURL: URL?
    let initialIssue: String?
    let onComplete: @MainActor (String) async -> String?
    let onCancel: @MainActor () -> Void

    var body: some View {
        NavigationStack {
            ClosedSourcePage(title: "图书馆校园登录")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", action: onCancel)
                    }
                }
        }
    }
}
