import SwiftUI

struct SettingsView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.homePreferences) private var homePreferences
    @Environment(\.diagnostics) private var diagnostics
    @Environment(SchoolAccountModel.self) private var account
    let timetable: TimetableModel
    let preferences: CampusPreferenceStore
    let setPreferredCampus: (CampusChoice) -> Void
    let openAccount: () -> Void
    let syncWidgetSnapshots: () async -> [WidgetSnapshotSource: WidgetSnapshotWriteResult]
    var onOpenUserGuide: () -> Void = {}
    var onOpenWhatsNew: () -> Void = {}
    var onOpenOnboarding: () -> Void = {}
    var communityAuth: CommunityAuthModel? = nil
    var tabs: CampusRootTabs? = nil
    @State private var confirmSignOut = false
    @State private var showCommunityAuthSheet = false
    @State private var showCommunityAccountSheet = false
    @AppStorage("timetable.syncFullSemester") private var syncFullSemester = false

    private var appVersionSummary: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2"
        if diagnostics.enabled {
            return "v\(short) · 诊断开启中"
        }
        return "v\(short)"
    }

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    PocketHaptics.impactLight()
                    openAccount()
                } label: {
                    PocketCard {
                        HStack(spacing: 12) {
                            PocketIconBadge(icon: "person.badge.key", tint: appearance.resolvedAccentColor, size: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("学校账号").font(.headline).foregroundStyle(.primary)
                                Text(accountSummary).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                        }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(PocketPressButtonStyle(pressedScale: 0.985))
                .accessibilityLabel("学校账号")
                .accessibilityValue(accountSummary)

                if let communityAuth {
                    Button {
                        PocketHaptics.impactLight()
                        if communityAuth.user == nil {
                            showCommunityAuthSheet = true
                        } else {
                            showCommunityAccountSheet = true
                        }
                    } label: {
                        PocketCard {
                            HStack(spacing: 12) {
                                PocketIconBadge(icon: "envelope.badge.shield.half.filled", tint: appearance.resolvedAccentColor, size: 38)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("校园评价账号").font(.headline).foregroundStyle(.primary)
                                    Text(communityAccountSummary(communityAuth))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(PocketPressButtonStyle(pressedScale: 0.985))
                    .accessibilityLabel("校园评价账号")
                }

                PocketSectionLabel("校园")
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("常用校区")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                            ForEach(CampusChoice.allCases) { campus in
                                PocketChip(
                                    title: campus.name,
                                    selected: preferences.preferredCampus == campus,
                                    horizontalPadding: 16
                                ) {
                                    setPreferredCampus(campus)
                                }
                            }
                        }
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("课表会话", icon: "person.crop.circle", color: appearance.resolvedAccentColor)
                        LabeledContent("状态", value: timetable.session.description)
                        if EditionViews.online {
                            Toggle("刷新课表时默认同步整学期", isOn: $syncFullSemester)
                            Text("仅在手动同步时联网；关闭时按需同步当前周。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let progress = timetable.semesterSyncProgress {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("正在同步 \(progress.termLabel)（第 \(progress.currentWeek) 周 · \(progress.completedWeeks)/\(progress.totalWeeks)）")
                                        .font(.subheadline)
                                    ProgressView(
                                        value: Double(progress.completedWeeks),
                                        total: Double(max(1, progress.totalWeeks))
                                    )
                                    Button("停止同步", role: .destructive) {
                                        timetable.cancelSemesterSync()
                                    }
                                    .pocketSecondaryButton()
                                }
                            } else {
                                Button("一键同步整学期课表") {
                                    Task { await timetable.synchronizeSemester(account: account) }
                                }
                                .pocketPrimaryButton()
                                .disabled(!timetable.allowsWeekActions)
                            }
                            if let summary = timetable.semesterSyncSummary {
                                Text(summary.summaryText)
                                    .font(.footnote)
                                    .foregroundStyle(summary.failure != nil ? .red : .secondary)
                            }
                            if timetable.session == .signedOut {
                                Button("使用校方网页登录") {
                                    Task { await timetable.beginLogin(account: account, useSavedCredentials: false) }
                                }
                                .pocketSecondaryButton()
                                .disabled(!timetable.allowsWeekActions)
                            }
                        } else {
                            Text("校园课表在线同步已按安全要求闭源。").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Divider()
                        if timetable.session == .cleanupRequired {
                            Button("重试清除缓存", role: .destructive) { Task { await timetable.signOut() } }
                        } else {
                            Button("退出登录并清除课表缓存", role: .destructive) { confirmSignOut = true }
                                .disabled(timetable.session.isChanging)
                        }
                        if let issue = timetable.notice {
                            Text("\(issue.title)。\(issue.detail)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("仅清除校园课表缓存，保留导入课表与已保存账号。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                PocketSectionLabel("应用")
                if let tabs {
                    PocketCard {
                        Toggle(
                            isOn: Binding(
                                get: { tabs.diningBottomTabEnabled },
                                set: { tabs.setDiningBottomTabEnabled($0) }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("底栏显示食堂评价").font(.subheadline.weight(.semibold))
                                Text("关闭后底栏恢复 4 项，仍可从「服务 → 校园生活」进入")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(appearance.resolvedAccentColor)
                    }
                }
                PocketCard {
                    VStack(spacing: 12) {
                        NavigationLink { HomeSettingsView() } label: {
                            settingsRow("首页设置", subtitle: homePreferences.summaryText, icon: "house.fill", color: appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)

                        Divider()

                        NavigationLink { AppearanceSettingsView() } label: {
                            settingsRow("外观", subtitle: appearance.summaryText, icon: "paintpalette", color: appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)

                        Divider()

                        NavigationLink {
                            WidgetSettingsView(syncSnapshots: syncWidgetSnapshots)
                        } label: {
                            settingsRow("桌面与锁屏小组件", subtitle: "添加方法与同步状态", icon: "square.grid.2x2", color: appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)

                        Divider()

                        NavigationLink {
                            AboutSettingsView(
                                onOpenUserGuide: onOpenUserGuide,
                                onOpenWhatsNew: onOpenWhatsNew,
                                onOpenOnboarding: onOpenOnboarding
                            )
                        } label: {
                            settingsRow("关于 UPC Pocket", subtitle: appVersionSummary, icon: "info.circle", color: appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
                IcpFilingFooter(showLabel: false)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("退出登录并清除课表缓存？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出并清除", role: .destructive) { Task { await timetable.signOut() } }
            Button("取消", role: .cancel) {}
        } message: { Text("此操作会删除已有校园课表缓存，本机导入的课表可以继续查看。") }
        .onAppear {
            communityAuth?.loadLocalSessionIfNeeded()
        }
        .sheet(isPresented: $showCommunityAuthSheet) {
            if let communityAuth {
                CommunityAuthSheet(auth: communityAuth)
            }
        }
        .sheet(isPresented: $showCommunityAccountSheet) {
            if let communityAuth {
                CommunityAccountSheet(auth: communityAuth)
            }
        }
    }

    private func communityAccountSummary(_ auth: CommunityAuthModel) -> String {
        guard let user = auth.user else {
            return "未登录 · 食堂评价与课程评价共用"
        }
        return "\(user.nickname) · \(user.accountKind.label)"
    }

    private var accountSummary: String {
        let summary: String = switch account.status {
        case .loading: "正在读取账号"
        case .missing: "未设置 · 保存账号和密码"
        case .saved: account.cleanupRequired ? "账号缓存待清理" : "已保存 · \(account.maskedUsername ?? "***")"
        case .corrupted: "账号数据损坏 · 请处理"
        case .unavailable: "无法读取 · 请重试"
        }
        if account.cleanupRequired && account.status != .saved {
            return "\(summary) · 账号缓存待清理"
        }
        return timetable.session == .cleanupRequired && !account.cleanupRequired ? "\(summary) · 课表缓存待清理" : summary
    }

    private func heading(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private func settingsRow(_ title: String, subtitle: String? = nil, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            PocketIconBadge(icon: icon, tint: color, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
