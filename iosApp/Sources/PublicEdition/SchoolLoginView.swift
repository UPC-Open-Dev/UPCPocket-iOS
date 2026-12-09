import SwiftUI

struct SchoolLoginView: View {
    let attempt: SchoolLogin
    let timetable: TimetableModel

    var body: some View {
        NavigationStack {
            ClosedSourcePage(title: "校园登录")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { Task { await timetable.cancelLogin() } }
                    }
                }
        }
    }
}

struct SchoolWebView: View {
    let attempt: SchoolLogin
    let onFailure: @MainActor (PocketIssue) -> Void
    let onLanding: @MainActor (String, [HTTPCookie]) async -> Void

    var body: some View {
        ClosedSourceNotice()
    }
}
