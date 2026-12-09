import SwiftUI

enum LibraryLoginPolicy {
    static func allows(_ url: URL) -> Bool { false }
    static func isSeatPage(_ url: URL) -> Bool { false }
    static func appToken(_ url: URL) -> String? { nil }
}

struct LibraryLoginWebView: View {
    let failed: @MainActor (String) -> Void
    let token: @MainActor (String, Bool) -> Void

    var body: some View {
        ClosedSourceNotice()
    }
}
