import SwiftUI

struct AboutSettingsView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.toastCenter) private var toastCenter

    var onOpenUserGuide: () -> Void = {}
    var onOpenWhatsNew: () -> Void = {}
    var onOpenOnboarding: () -> Void = {}

    @State private var previewReport: DiagnosticPreviewItem?
    @State private var exportedFile: DiagnosticExportItem?
    @State private var diagnosticBusy = false
    @State private var diagnosticNotice: String?
    private let communityGroupNumber = "1128474392"

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "1.2"
        let build = (info?["CFBundleVersion"] as? String) ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        PageScroll(maxWidth: 680) {
            VStack(alignment: .leading, spacing: 14) {
                heroCard
                PocketSectionLabel("社区交流")
                communityCard
                PocketSectionLabel("使用指南")
                usageGuideCard
                PocketSectionLabel("现在能用")
                capabilitiesCard
                PocketSectionLabel("数据与隐私")
                privacyCard
                PocketSectionLabel("诊断")
                diagnosticsCard
                PocketSectionLabel("数据来源与使用边界")
                sourcesAndBoundariesCard
                PocketSectionLabel("开源与致谢")
                openSourceCard
                IcpFilingFooter(showLabel: true)
            }
        }
        .navigationTitle("关于 UPC Pocket")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $previewReport) { item in
            DiagnosticReportPreviewSheet(text: item.text)
        }
        .sheet(item: $exportedFile) { item in
            DiagnosticExportShareSheet(fileURL: item.url)
        }
        .task {
            await diagnostics.refreshCount()
        }
    }

    @Environment(\.colorScheme) private var scheme

    private var heroCard: some View {
        let shape = PocketStyle.continuous(PocketStyle.Radius.card)
        let bg = scheme == .dark
            ? appearance.resolvedSelectionColor.opacity(0.55)
            : appearance.resolvedAccentColor.opacity(0.14)
        return VStack(alignment: .leading, spacing: 12) {
            PocketIconBadge(icon: "info.circle", tint: scheme == .dark ? .white : appearance.resolvedAccentColor, size: 38)
            Text("UPC Pocket")
                .font(.title2.weight(.bold))
                .foregroundStyle(scheme == .dark ? .white : .primary)
            Text("中国石油大学（华东）的校园日常工具。非学校官方应用。")
                .font(.subheadline)
                .foregroundStyle(scheme == .dark ? Color.white.opacity(0.82) : .secondary)
            Text("版本 \(appVersionText)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(scheme == .dark ? Color.white.opacity(0.72) : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(bg, in: shape)
        .overlay {
            shape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.12) : appearance.resolvedAccentColor.opacity(0.20),
                lineWidth: 0.8
            )
        }
    }

    private var usageGuideCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                guideNavRow("使用说明书", subtitle: "按场景查阅全部功能与常见问题", icon: "book.pages", color: appearance.resolvedAccentColor, action: onOpenUserGuide)
                Divider()
                guideNavRow("版本更新亮点", subtitle: "查看 v\(GuideEdition.currentRelease.versionLabel) 新变化", icon: "sparkles", color: appearance.resolvedAccentColor, action: onOpenWhatsNew)
                Divider()
                guideNavRow("重新查看新手引导", subtitle: "调整常用校区与界面风格", icon: "graduationcap.fill", color: appearance.resolvedAccentColor, action: onOpenOnboarding)
                Divider()
                bullet(EditionViews.online ? "学校账号：在设置保存学号与密码；首次或改密、换号后请重新同步课表。" : "学校账号可在设置中管理，用于读取已有的本机账号快照。公开版已抽离 CAS 校园认证。")
                bullet("在课表页导入 V3 文件或粘贴文本，选学期和周次后可查看课程详情。已有校园课表缓存也可离线查看。")
                bullet("桌面与锁屏小组件可从系统组件库添加。打开「设置 → 桌面与锁屏小组件」可查看添加步骤和快照状态。")
                ForEach(PocketWidget.allCases) { widget in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(widget.title).font(.subheadline.weight(.medium))
                        Text(widget.sizeLabel).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                bullet(EditionViews.online ? "校园卡余额、宿舍电量、空闲教室与图书馆预约可按需同步。" : "校园接口、校园地图和古镇口教学楼平面图入口显示闭源说明。")
            }
        }
    }

    private func guideNavRow(_ title: String, subtitle: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                PocketIconBadge(icon: icon, tint: color, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var capabilitiesCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                bullet("首页个性化：支持模块显示与排序、时段校园横幅、节日诗词或自定义座右铭、纪念日计时及隐私遮罩。")
                bullet("外观与背景：支持浅/深色、液态玻璃/质感表面、8 组强调色与取色卡、全局及校园卡背景图与透明度。")
                bullet("可离线查看导入课表、已有课表缓存及 AES-GCM 加密成绩快照，并结合公开培养方案估算学分进度。")
                bullet("失物招领：无需登录学校账号即可浏览、筛选与发布寻物/招领信息，信息自发布起保留 7 天并支持本机管理或举报。")
                bullet("可离线查校园通讯录、查看公开培养方案，使用本机待办、一次性提醒、番茄钟和脱敏诊断。")
            }
        }
    }

    private var privacyCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                bullet("学校账号保存在系统钥匙串并标记仅本机可用，不参与系统备份；切换、改密或删除账号后会立即清理各个人业务缓存。")
                bullet("成绩离线快照使用 AES-GCM 与钥匙串随机密钥加密；背景图、个人日程与课表快照仅保存在本机沙盒。")
                bullet("失物招领直连独立社区服务（lostfound.upcpocket.cn），不发送学校账号或 Cookie；发布凭证独立保存在本机且不参与备份，更换或删除学校账号不会清除。")
                bullet(EditionViews.online ? "校方服务由用户主动同步；离线数据保存在本机。" : "公开版的课表导入、快照读取、培养方案和诊断在本机完成。")
                bullet("本 App 无后台自动轮询、无自动抢课/自动签到。")
            }
        }
    }

    private var diagnosticsCard: some View {
        let accent = appearance.resolvedAccentColor
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(
                    get: { diagnostics.enabled },
                    set: { value in
                        diagnosticBusy = true
                        diagnosticNotice = nil
                        Task {
                            await diagnostics.setEnabled(value)
                            diagnosticBusy = false
                            PocketHaptics.selection()
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用本机诊断记录").font(.subheadline.weight(.semibold))
                        Text("默认关闭。仅保存固定枚举操作状态码，不包含 URL、Cookie、正文、账号、课表或报错原文。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(diagnostics.busy || diagnosticBusy)
                .tint(accent)

                HStack {
                    Text(diagnostics.enabled ? "记录已开启（最多保留 24 小时 / 1 MiB）" : "记录已关闭")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("已记录 \(diagnostics.recordCount) 条")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if let message = diagnosticNotice ?? diagnostics.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button {
                        diagnosticBusy = true
                        diagnosticNotice = nil
                        Task {
                            let text = await diagnostics.buildSanitizedReport()
                            diagnosticBusy = false
                            if let text {
                                previewReport = DiagnosticPreviewItem(text: text)
                            } else {
                                diagnosticNotice = "当前没有可预览的诊断记录。"
                                PocketHaptics.warning()
                            }
                        }
                    } label: {
                        Text("预览报告")
                            .frame(maxWidth: .infinity)
                    }
                    .pocketSecondaryButton()
                    .disabled(diagnosticBusy || diagnostics.busy || diagnostics.recordCount == 0)

                    Button {
                        diagnosticBusy = true
                        diagnosticNotice = nil
                        Task {
                            let url = await diagnostics.exportReportFile()
                            diagnosticBusy = false
                            if let url {
                                exportedFile = DiagnosticExportItem(url: url)
                                PocketHaptics.success()
                            } else {
                                diagnosticNotice = "当前没有可导出的诊断记录。"
                                PocketHaptics.warning()
                            }
                        }
                    } label: {
                        Text("导出分享")
                            .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(diagnosticBusy || diagnostics.busy || diagnostics.recordCount == 0)

                    Button("清除", role: .destructive) {
                        diagnosticBusy = true
                        diagnosticNotice = nil
                        Task {
                            await diagnostics.clearNow()
                            diagnosticBusy = false
                            PocketHaptics.selection()
                        }
                    }
                    .pocketSecondaryButton(tint: .red)
                    .disabled(diagnosticBusy || diagnostics.busy)
                }
            }
        }
    }

    private var sourcesAndBoundariesCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                bullet(EditionViews.online ? "校方服务受网络与认证策略影响，请以校方页面为准。" : "自 2026 年 12 月 8 日起，校内网络接口与 CAS 认证已按安全要求闭源抽离。公开版保留接口骨架。")
                bullet(EditionViews.online ? "校园地图与楼层图仅供参考，请留意现场标识。" : "校园地图和古镇口教学楼平面图数据已按安全要求抽离，相关入口显示闭源提示。")
                bullet("培养方案进度仅根据随包公开培养方案 JSON 与本机成绩快照本地估算，不作为官方毕业资格审核依据。")
            }
        }
    }

    private var communityCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("UPC Pocket 交流群").font(.subheadline.weight(.semibold))
                Text("QQ群 \(communityGroupNumber)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button("复制群号") {
                        UIPasteboard.general.string = communityGroupNumber
                        PocketHaptics.success()
                        toastCenter.showStatus("已复制交流群号", icon: "doc.on.doc")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.resolvedAccentColor)
                    Link("在 GitHub 反馈 iOS 问题", destination: URL(string: "https://github.com/UPC-Open-Dev/UPCPocket-iOS/issues")!)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(appearance.resolvedAccentColor)
                }
            }
        }
    }

    private var openSourceCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Copyright © UPCPocket 开发团队")
                    .font(.subheadline.weight(.medium))
                bullet("分发衍生作品时须保留版权与署名及原项目链接，并按 AGPL-3.0 提供完整对应源码。修改版支持远程交互时，须向远程用户显著提供免费获取完整对应源码的途径。")
                bullet("部分校内接口、CAS 认证、校园地图与古镇口教学楼平面图数据已按安全要求闭源抽离。")
                Text("公开源码和 UPCPocketCore 0.4.1 采用 AGPL-3.0-only 许可。随包保留 Core 的上游 MIT 署名与许可。感谢 ZZUPocket、UPC Pocket Android 及参与试用、反馈和调试的同学。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider()

                Link(destination: URL(string: "https://github.com/UPC-Open-Dev/UPCPocket-iOS")!) {
                    linkRow("UPCPocket-iOS 仓库", icon: "link")
                }
                Link(destination: URL(string: "https://github.com/dlam12138/UPCPocket")!) {
                    linkRow("UPC Pocket Android 原版", icon: "link")
                }
                Link(destination: URL(string: "https://github.com/dlam12138/UPCPocketCore/tree/d99f85177e849d02fa8b92d3f00f0637e805d3aa")!) {
                    linkRow("UPCPocketCore 0.4.1 对应源码", icon: "link")
                }
                Link(destination: URL(string: "https://github.com/3beuml/ZZUPocket")!) {
                    linkRow("上游参考 ZZUPocket (MIT)", icon: "link")
                }

                Divider()

                NavigationLink {
                    OpenSourceLicensesView()
                } label: {
                    HStack {
                        Label("随包开源许可证文本", systemImage: "doc.text")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color, size: 32)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private func infoPill(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }

    private func bullet(_ text: String) -> some View {
        Text("· \(text)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func linkRow(_ title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
            Spacer()
            Image(systemName: "arrow.up.right.square")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

private struct DiagnosticPreviewItem: Identifiable {
    let id = UUID()
    let text: String
}

private struct DiagnosticExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct DiagnosticReportPreviewSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("以下报告已脱敏，不含账号、学号、密码、URL、网页正文、课表名称或系统报错原文：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.primary.opacity(0.05), in: PocketStyle.continuous(PocketStyle.Radius.control))
                }
                .padding()
            }
            .navigationTitle("脱敏诊断报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copied ? "已复制" : "复制") {
                        UIPasteboard.general.string = text
                        copied = true
                        PocketHaptics.success()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct DiagnosticExportShareSheet: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 520) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 14) {
                        PocketIconBadge(icon: "doc.zipper", tint: .blue, size: 42)
                        Text("脱敏诊断报告已就绪").font(.headline)
                        Text("文件：\(fileURL.lastPathComponent)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text("报告仅包含应用/系统元信息与固定枚举状态码，可在系统分享前再次核对内容。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ShareLink(item: fileURL) {
                            Label("分享诊断报告", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .pocketPrimaryButton()
                    }
                }
            }
            .navigationTitle("导出诊断报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct OpenSourceLicensesView: View {
    private struct BundleLicense: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let content: String
    }

    private var entries: [BundleLicense] {
        let specs: [(title: String, subtitle: String, name: String, ext: String?)] = [
            ("UPC Pocket 与 UPCPocketCore 主许可证", "GNU AGPL-3.0-only", "LICENSE", nil),
            ("UPCPocketCore 上游许可", "MIT License", "UPCPocketCore-MIT", "txt"),
            ("通讯录资源许可", "Apache / 项目开源协议", "DirectoryLicense", "txt"),
            ("首页头图插画许可", "资源署名与使用许可", "AndroidBannerLicense", "txt"),
        ]
        return specs.compactMap { spec in
            let url = spec.ext.flatMap { Bundle.main.url(forResource: spec.name, withExtension: $0) }
                ?? Bundle.main.url(forResource: spec.name, withExtension: nil)
            guard let url, let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return BundleLicense(id: spec.name, title: spec.title, subtitle: spec.subtitle, content: trimmed)
        }
    }

    var body: some View {
        PageScroll(maxWidth: 720) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(entries) { entry in
                    PocketCard {
                        DisclosureGroup {
                            Text(entry.content)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .padding(.top, 8)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.headline).foregroundStyle(.primary)
                                Text(entry.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if entries.isEmpty {
                    StatePanel(title: "未读取到随包许可文件", detail: "请检查应用安装包资源目录。", icon: "doc.text")
                }
            }
        }
        .navigationTitle("开源许可证")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct IcpFilingFooter: View {
    static let filingNumber = "蜀ICP备2026078494号-2A"
    static let lookupURL = URL(string: "https://beian.miit.gov.cn/")!

    let showLabel: Bool

    var displayText: String {
        showLabel ? "ICP 备案号：\(Self.filingNumber)" : Self.filingNumber
    }

    var body: some View {
        Link(destination: Self.lookupURL) {
            Text(displayText)
                .font(showLabel ? .footnote : .caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("工信部 ICP 备案查询：\(Self.filingNumber)")
        .accessibilityIdentifier("icp.filingFooter")
    }
}
