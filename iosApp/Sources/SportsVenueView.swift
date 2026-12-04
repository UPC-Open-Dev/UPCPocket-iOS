import SwiftUI
import UPCPocketKit
import UIKit

enum SportsVenue: Hashable {
    case gym, pool

    static let account = CampusGuideBridge.shared.accountName

    var title: String {
        switch self {
        case .gym: "体育馆预约"
        case .pool: "游泳馆预约"
        }
    }

    var menu: String {
        switch self {
        case .gym: CampusGuideBridge.shared.gymMenuPath
        case .pool: CampusGuideBridge.shared.poolMenuPath
        }
    }

    var officialURL: URL {
        switch self {
        case .gym: URL(string: CampusGuideBridge.shared.gymRulesUrl)!
        case .pool: URL(string: CampusGuideBridge.shared.poolIntroUrl)!
        }
    }
}

struct SportsVenueView: View {
    @Environment(\.openURL) private var openURL
    @State private var status: String?
    let venue: SportsVenue

    var body: some View {
        PageScroll(maxWidth: 620) {
            PocketCard {
                VStack(alignment: .leading, spacing: 12) {
                    if venue == .pool {
                        Label("唐岛湾校区", systemImage: "mappin")
                            .foregroundStyle(.secondary)
                    }
                    Text("在微信搜索公众号「\(SportsVenue.account)」，按以下菜单查看场次并预约。")
                    Text(venue.menu).font(.headline)
                    Button("复制公众号名并打开微信", systemImage: "doc.on.doc", action: openWeChat)
                        .buttonStyle(.borderedProminent)
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    Link(destination: venue.officialURL) {
                        Label(venue == .gym ? "学校场馆预约规则" : "学校游泳馆介绍", systemImage: "arrow.up.right.square")
                    }
                    .font(.subheadline)
                }
            }
        }
        .navigationTitle(venue.title)
    }

    private func openWeChat() {
        UIPasteboard.general.string = SportsVenue.account
        openURL(URL(string: "weixin://")!) { accepted in
            status = accepted ? "已复制公众号名，请在微信中搜索。" : "已复制公众号名，请手动打开微信搜索。"
        }
    }
}
