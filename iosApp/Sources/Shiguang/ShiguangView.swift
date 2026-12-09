import SwiftUI

struct ShiguangView: View {
    var body: some View {
        ClosedSourcePage(title: "石光活动")
    }
}

enum ShiguangWebPolicy {
    static func callback(_ url: URL, method: String, mainFrame: Bool) -> Bool { false }
    static func allowsCAS(_ url: URL) -> Bool { false }
}
