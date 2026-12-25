import SwiftUI

struct OnboardingOverlay: View {
    private static let totalSteps = 3

    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    let preferredCampus: CampusChoice
    let surface: AppearanceSurface
    let mode: AppearanceMode
    let onPreferredCampusChange: (CampusChoice) -> Void
    let onSurfaceChange: (AppearanceSurface) -> Void
    let onModeChange: (AppearanceMode) -> Void
    let onComplete: (_ openAccount: Bool) -> Void
    let onOpenUserGuide: () -> Void
    var isReplay = false

    var body: some View {
        let accent = appearance.resolvedAccentColor
        ZStack {
            PocketBackdrop()
            VStack(spacing: 0) {
                topBar
                TabView(selection: $step) {
                    welcomePage(accent: accent).tag(0)
                    preferencesPage(accent: accent).tag(1)
                    readyPage(accent: accent).tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                bottomBar(accent: accent)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding_overlay")
    }

    private var topBar: some View {
        HStack {
            Text("\(step + 1) / \(Self.totalSteps)")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button(isReplay ? "关闭" : "跳过") {
                onComplete(false)
            }
            .font(.subheadline.weight(.medium))
            .accessibilityIdentifier("onboarding_skip_button")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func welcomePage(accent: Color) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Spacer(minLength: 8)
                PocketIconBadge(icon: "graduationcap.fill", tint: accent, size: 58)
                VStack(alignment: .leading, spacing: 6) {
                    Text("欢迎使用 UPC Pocket")
                        .font(.title2.weight(.bold))
                    Text("面向中国石油大学（华东）的校园日常工具 · 非学校官方应用")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 10) {
                    ForEach(GuideEdition.onboardingWelcomeHighlights) { point in
                        PocketCard {
                            HStack(alignment: .top, spacing: 12) {
                                PocketIconBadge(icon: point.icon, tint: accent, size: 38)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(point.title)
                                        .font(.subheadline.weight(.semibold))
                                    Text(point.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func preferencesPage(accent: Color) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("按你的习惯快速设置")
                        .font(.title2.weight(.bold))
                    Text("选项即时生效，之后可在设置页随时更改。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("常用校区")
                                .font(.subheadline.weight(.semibold))
                            Text("默认聚焦所选校区的服务与空闲教室，页内仍可临时切换。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            ForEach(CampusChoice.allCases) { campus in
                                PocketChip(
                                    title: campus.name,
                                    selected: preferredCampus == campus,
                                    expands: true
                                ) {
                                    onPreferredCampusChange(campus)
                                }
                                .accessibilityIdentifier("onboarding_campus_\(campus.rawValue)")
                            }
                        }
                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("外观材质与显示模式")
                                .font(.subheadline.weight(.semibold))
                            Text("轻点即可实时预览整体材质与深浅配色。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            ForEach(AppearanceSurface.allCases) { option in
                                let selected = surface == option
                                Button {
                                    PocketHaptics.selection()
                                    onSurfaceChange(option)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(option.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            if selected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(accent)
                                            }
                                        }
                                        Text(option.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                                    .background(
                                        selected ? accent.opacity(0.14) : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(selected ? accent : Color.primary.opacity(0.12), lineWidth: selected ? 1.5 : 0.75)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("onboarding_surface_\(option.rawValue)")
                            }
                        }
                        Picker("显示模式", selection: Binding(get: { mode }, set: { onModeChange($0) })) {
                            ForEach(AppearanceMode.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func readyPage(accent: Color) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Spacer(minLength: 8)
                PocketIconBadge(icon: "checkmark.circle.fill", tint: accent, size: 58)
                VStack(alignment: .leading, spacing: 6) {
                    Text("设置好了，随时开始")
                        .font(.title2.weight(.bold))
                    Text(GuideEdition.onboardingReadySummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if GuideEdition.showAccountShortcut {
                            Text("保存学校账号（可选）")
                                .font(.subheadline.weight(.semibold))
                            Text(GuideEdition.onboardingAccountHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("去保存学校账号") {
                                onComplete(true)
                            }
                            .pocketSecondaryButton()
                            .accessibilityIdentifier("onboarding_account_button")
                        } else {
                            Text(GuideEdition.onboardingAccountHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                PocketCard {
                    Button {
                        onOpenUserGuide()
                    } label: {
                        HStack(spacing: 12) {
                            PocketIconBadge(icon: "book.pages", tint: .teal, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("浏览使用说明书")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("随时在「设置 → 关于 → 使用指南」再次打开")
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
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func bottomBar(accent: Color) -> some View {
        let isLast = step == Self.totalSteps - 1
        let primaryTitle: String = if !isLast {
            "下一步"
        } else if isReplay {
            "完成"
        } else {
            "开始使用"
        }

        return HStack {
            HStack {
                if step > 0 {
                    Button("上一步") {
                        move(to: step - 1)
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
            .frame(width: 80, alignment: .leading)

            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<Self.totalSteps, id: \.self) { index in
                    let selected = step == index
                    Capsule()
                        .fill(selected ? accent : Color.secondary.opacity(0.32))
                        .frame(width: selected ? 20 : 6, height: 6)
                        .animation(reduceMotion ? nil : PocketMotion.snappy, value: step)
                }
            }
            Spacer()

            Button(primaryTitle) {
                if isLast {
                    onComplete(false)
                } else {
                    move(to: step + 1)
                }
            }
            .pocketPrimaryButton()
            .accessibilityIdentifier("onboarding_primary_button")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 18)
    }

    private func move(to next: Int) {
        let bounded = min(Self.totalSteps - 1, max(0, next))
        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
            step = bounded
        }
    }
}
