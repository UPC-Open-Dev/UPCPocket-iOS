import SwiftUI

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

    var reservationURL: URL? { nil }
}

struct LibraryBranchesView: View {
    var body: some View {
        PageScroll(maxWidth: 600) {
            VStack(spacing: 12) {
                ForEach(LibraryBranch.allCases) { branch in
                    NavigationLink {
                        ClosedSourcePage(title: branch.name)
                    } label: {
                        branchCard(branch, icon: "chevron.right")
                    }
                    .buttonStyle(.plain)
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
