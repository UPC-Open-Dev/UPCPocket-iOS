import SwiftUI

struct ClosedSourceNotice: View {
    var detail = PocketIssue.closedSource.detail

    var body: some View {
        StatePanel(title: PocketIssue.closedSource.title, detail: detail, icon: "lock")
    }
}

struct ClosedSourcePage: View {
    let title: String
    var detail = PocketIssue.closedSource.detail

    var body: some View {
        PageScroll(maxWidth: 640) {
            ClosedSourceNotice(detail: detail)
        }
        .navigationTitle(title)
    }
}
