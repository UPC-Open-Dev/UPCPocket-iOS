import SwiftUI

struct SettingsView: View {
    @Environment(\.appearance) private var appearance
    @Environment(SchoolAccountModel.self) private var account
    let timetable: TimetableModel
    let classrooms: ClassroomModel
    let openAccount: () -> Void
    @State private var confirmSignOut = false

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(alignment: .leading, spacing: 14) {
                Button(action: openAccount) {
                    PocketCard {
                        HStack(spacing: 10) {
                            PocketIconBadge(icon: "person.badge.key", tint: appearance.accent.color)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("学校账号").font(.headline)
                                Text(accountSummary).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                        }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("学校账号")
                .accessibilityValue(accountSummary)

                Text("校园").font(.headline).accessibilityAddTraits(.isHeader)
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("常用校区", icon: "mappin", color: .indigo)
                        Picker("常用校区", selection: Binding(
                            get: { classrooms.preferredCampus }, set: classrooms.setPreferredCampus
                        )) {
                            ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        heading("课表会话", icon: "person.crop.circle", color: appearance.accent.color)
                        LabeledContent("状态", value: timetable.session.description)
                        if timetable.session == .signedOut {
                            Button("使用校方网页登录") { Task { await timetable.beginLogin(account: account, useSavedCredentials: false) } }
                                .buttonStyle(.borderedProminent).disabled(!timetable.allowsWeekActions)
                        }
                        if timetable.session == .cleanupRequired {
                            Button("重试清除缓存", role: .destructive) { Task { await timetable.signOut() } }
                        } else {
                            Button("退出登录并清除课表缓存", role: .destructive) { confirmSignOut = true }
                                .disabled(timetable.session.isChanging)
                        }
                        if let issue = timetable.notice {
                            Text("\(issue.title)。\(issue.detail)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("已同步的教学周保存在本机。退出登录后会清除这些课程，保存的学校账号不会删除。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                Text("应用").font(.headline).accessibilityAddTraits(.isHeader)
                PocketCard {
                    NavigationLink { AppearanceSettingsView() } label: {
                        settingsRow("外观", icon: "paintpalette", color: appearance.accent.color)
                    }.buttonStyle(.plain)
                }
                PocketCard {
                    NavigationLink { AboutSettingsView() } label: {
                        settingsRow("关于 UPC Pocket", icon: "info.circle", color: .teal)
                    }.buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("退出登录并清除课表缓存？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("退出并清除", role: .destructive) { Task { await timetable.signOut() } }
            Button("取消", role: .cancel) {}
        } message: { Text("再次查看课表时，需要登录并重新同步所需教学周。") }
    }

    private var accountSummary: String {
        let summary: String = switch account.status {
        case .loading: "正在读取账号"
        case .missing: "未设置 · 保存账号和密码"
        case .saved: "已保存 · \(account.maskedUsername ?? "***")"
        case .corrupted: "账号数据损坏 · 请处理"
        case .unavailable: "无法读取 · 请重试"
        }
        return timetable.session == .cleanupRequired ? "\(summary) · 课表缓存待清理" : summary
    }

    private func heading(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private func settingsRow(_ title: String, icon: String, color: Color) -> some View {
        HStack {
            heading(title, icon: icon, color: color)
            Spacer()
            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
        }.contentShape(Rectangle())
    }
}

private struct AppearanceSettingsView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        PageScroll(maxWidth: 650) {
            PocketCard {
                @Bindable var settings = appearance
                VStack(alignment: .leading, spacing: 12) {
                    Picker("显示模式", selection: $settings.mode) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("表面样式", selection: $settings.surface) {
                        ForEach(AppearanceSurface.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("强调色", selection: $settings.accent) {
                        ForEach(AppearanceAccent.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("课表配色", selection: $settings.palette) {
                        ForEach(AppearancePalette.allCases) { Text($0.title).tag($0) }
                    }
                    HStack(spacing: 4) {
                        let colors = appearance.palette.colors
                        ForEach(colors.indices, id: \.self) { index in
                            Capsule().fill(colors[index]).frame(height: 8)
                        }
                    }.accessibilityHidden(true)
                    if reduceTransparency && appearance.surface == .glass {
                        Text("已按系统减弱透明度设置使用实色背景。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("外观").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutSettingsView: View {
    var body: some View {
        PageScroll(maxWidth: 650) {
            PocketCard {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "原型")
                    Text("面向中国石油大学（华东）的非官方校园工具。校园账号登录由学校统一认证页面处理。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Link("项目主页", destination: URL(string: "https://github.com/UPC-Open-Dev/UPCPocket-iOS")!)
                }
            }
        }.navigationTitle("关于 UPC Pocket").navigationBarTitleDisplayMode(.inline)
    }
}
