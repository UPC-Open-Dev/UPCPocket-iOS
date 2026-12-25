import SwiftUI

struct WhatsNewSheet: View {
    @Environment(\.appearance) private var appearance
    let release: ReleaseGuide
    let canNavigate: (GuideTarget) -> Bool
    let onAction: (GuideTarget) -> Void
    let onOpenUserGuide: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let accent = appearance.resolvedAccentColor
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("v\(release.versionLabel)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(accent.opacity(0.14), in: Capsule())
                            Text(release.headline)
                                .font(.title2.weight(.bold))
                            Text(release.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 10) {
                            ForEach(release.highlights) { highlight in
                                PocketCard {
                                    HStack(alignment: .top, spacing: 12) {
                                        PocketIconBadge(icon: highlight.icon, tint: accent, size: 38)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(highlight.title)
                                                .font(.subheadline.weight(.semibold))
                                            Text(highlight.summary)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            if let action = highlight.action, canNavigate(action.target) {
                                                Button(action.label) {
                                                    onAction(action.target)
                                                }
                                                .font(.caption.weight(.semibold))
                                                .padding(.top, 2)
                                                .accessibilityIdentifier("whats_new_action_\(highlight.id)")
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }

                Divider()
                HStack(spacing: 10) {
                    Button {
                        onOpenUserGuide()
                    } label: {
                        Text("使用说明书")
                            .frame(maxWidth: .infinity)
                    }
                    .pocketSecondaryButton()
                    .accessibilityIdentifier("whats_new_manual_button")

                    Button {
                        onDismiss()
                    } label: {
                        Text("知道了")
                            .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .accessibilityIdentifier("whats_new_dismiss_button")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(PocketBackdrop())
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}
