import SwiftUI
import UPCPocketKit

enum LibraryBranch: CaseIterable, Identifiable {
    case tangdaowan, guzhenkouEast, qiushi

    var id: Self { self }

    var name: String {
        switch self {
        case .tangdaowan: "唐岛湾图书馆"
        case .guzhenkouEast: "古镇口东区图书馆"
        case .qiushi: "求是图书馆"
        }
    }

    var reservationURL: URL {
        switch self {
        case .tangdaowan:
            URL(string: CampusGuideBridge.shared.tangdaowanLibrarySeats)!
        case .guzhenkouEast:
            URL(string: CampusGuideBridge.shared.guzhenkouEastLibrarySeats)!
        case .qiushi:
            URL(string: CampusGuideBridge.shared.qiushiLibrarySeats)!
        }
    }

    func usesNativeBooking(enabled: Bool) -> Bool {
        self == .tangdaowan && enabled
    }
}

struct LibraryBranchesView: View {
    let model: LibraryModel
    let open: (URL) -> Void

    var body: some View {
        PageScroll(maxWidth: 600) {
            VStack(spacing: 12) {
                ForEach(LibraryBranch.allCases) { branch in
                    if branch.usesNativeBooking(enabled: model.enabled) {
                        NavigationLink {
                            LibraryView(model: model)
                        } label: {
                            branchCard(branch, icon: "chevron.right")
                        }
                        .buttonStyle(.plain)
                    } else if branch == .tangdaowan {
                        NavigationLink {
                            LibraryReadOnlyView(openOfficial: { open(branch.reservationURL) })
                        } label: {
                            branchCard(branch, icon: "chevron.right")
                        }.buttonStyle(.plain)
                    } else {
                        Button {
                            open(branch.reservationURL)
                        } label: {
                            branchCard(branch, icon: "arrow.up.right")
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开该馆的官方预约网页")
                    }
                }
            }
        }
        .navigationTitle("图书馆座位预约")
    }

    private func branchCard(_ branch: LibraryBranch, icon: String) -> some View {
        PocketCard {
            HStack(spacing: 12) {
                PocketIconBadge(icon: "books.vertical")
                Text(branch.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}
