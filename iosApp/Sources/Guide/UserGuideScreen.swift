import SwiftUI

struct UserGuideScreen: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selectedCategoryID: String?
    @State private var expandedIDs: Set<String> = []

    let categories: [GuideCategory]
    let canNavigate: (GuideTarget) -> Bool
    let onAction: (GuideTarget) -> Void
    let onOpenWhatsNew: () -> Void
    let onOpenOnboarding: () -> Void

    var body: some View {
        let accent = appearance.resolvedAccentColor
        let filtered = GuideFilter.filterCategories(
            categories,
            selectedCategoryID: selectedCategoryID,
            query: query
        )
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        PageScroll(maxWidth: 740) {
            VStack(alignment: .leading, spacing: 12) {
                searchField
                filterBar

                if filtered.isEmpty {
                    StatePanel(
                        title: "没有找到相关说明",
                        detail: "换个关键词，或切回「全部」查看。",
                        icon: "magnifyingglass",
                        actionLabel: "清空搜索"
                    ) {
                        query = ""
                        selectedCategoryID = nil
                    }
                } else {
                    ForEach(filtered) { category in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(category.title)
                                .font(.headline)
                                .padding(.top, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(category.entries) { entry in
                                let isExpanded = hasQuery || expandedIDs.contains(entry.id)
                                entryCard(entry, expanded: isExpanded, hasQuery: hasQuery, accent: accent)
                            }
                        }
                    }
                }

                if !hasQuery {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("引导与更新")
                            .font(.headline)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        PocketCard {
                            VStack(spacing: 12) {
                                footerRow(
                                    title: "查看本版更新亮点",
                                    subtitle: "重看当前版本的重点变化",
                                    icon: "sparkles",
                                    tint: accent,
                                    action: onOpenWhatsNew
                                )
                                Divider()
                                footerRow(
                                    title: "重新查看新手引导",
                                    subtitle: "重温常用校区与外观风格设置",
                                    icon: "graduationcap.fill",
                                    tint: .teal,
                                    action: onOpenOnboarding
                                )
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("使用说明书")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索功能、问题或关键词", text: $query)
                .submitLabel(.search)
                .accessibilityIdentifier("guide_search_input")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(PocketStyle.card, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.12))
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PocketChip(title: "全部", selected: selectedCategoryID == nil) {
                    selectedCategoryID = nil
                }
                ForEach(categories) { category in
                    PocketChip(title: category.title, selected: selectedCategoryID == category.id) {
                        selectedCategoryID = selectedCategoryID == category.id ? nil : category.id
                    }
                }
            }
        }
    }

    private func entryCard(_ entry: GuideEntry, expanded: Bool, hasQuery: Bool, accent: Color) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    guard !hasQuery else { return }
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        if expandedIDs.contains(entry.id) {
                            expandedIDs.remove(entry.id)
                        } else {
                            expandedIDs.insert(entry.id)
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(expanded ? 4 : 2)
                        }
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("guide_entry_\(entry.id)")

                if expanded {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(entry.steps.enumerated()), id: \.offset) { index, step in
                            Text("\(index + 1). \(step)")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                        if let note = entry.note, !note.isEmpty {
                            Text("说明：\(note)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        }
                        if let action = entry.action, canNavigate(action.target) {
                            Button(action.label) {
                                onAction(action.target)
                            }
                            .pocketSecondaryButton()
                            .padding(.top, 4)
                        }
                    }
                }
            }
        }
    }

    private func footerRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PocketIconBadge(icon: icon, tint: tint, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
