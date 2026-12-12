import SwiftUI

enum EStationTab: String, CaseIterable, Identifiable {
    case services = "办事指南"
    case pending = "待处理"
    case applications = "在办"

    var id: Self { self }

    var personalSection: StationPersonalSection? {
        switch self {
        case .services: nil
        case .pending: .pending
        case .applications: .applications
        }
    }
}

struct EStationView: View {
    @Environment(SchoolAccountModel.self) private var account
    private let initialModel: EStationModel?
    let openAccount: () -> Void
    let openOfficial: (URL) -> Void

    @MainActor
    init(
        model: EStationModel? = nil,
        openAccount: @escaping () -> Void = {},
        openOfficial: @escaping (URL) -> Void
    ) {
        self.initialModel = model
        self.openAccount = openAccount
        self.openOfficial = openOfficial
    }

    var body: some View {
        EStationScreen(
            account: account,
            catalogModel: initialModel ?? EStationModel(),
            openAccount: openAccount,
            openOfficial: openOfficial
        )
    }
}

private struct EStationScreen: View {
    @Environment(SchoolAccountModel.self) private var account
    @State private var catalogModel: EStationModel
    @State private var personalModel: EStationPersonalModel
    @State private var tab: EStationTab = .services
    @State private var query = ""
    @State private var pendingOfficial: URL?
    let openAccount: () -> Void
    let openOfficial: (URL) -> Void

    init(
        account: SchoolAccountModel,
        catalogModel: EStationModel,
        openAccount: @escaping () -> Void,
        openOfficial: @escaping (URL) -> Void
    ) {
        _catalogModel = State(initialValue: catalogModel)
        _personalModel = State(initialValue: EStationPersonalModel(account: account))
        self.openAccount = openAccount
        self.openOfficial = openOfficial
    }

    private var isPersonalBusy: Bool {
        personalModel.phase == .opening || personalModel.phase == .verifying || personalModel.loading
    }

    private var isRefreshDisabled: Bool {
        switch tab {
        case .services: catalogModel.loading
        case .pending, .applications: isPersonalBusy || !personalModel.canUseAccount
        }
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                Picker("功能", selection: $tab) {
                    ForEach(EStationTab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                personalStatusBar

                switch tab {
                case .services:
                    servicesContent
                case .pending:
                    personalContent(.pending)
                case .applications:
                    personalContent(.applications)
                }
            }
        }
        .navigationTitle("e站通")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    refreshActiveTab()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")
                .disabled(isRefreshDisabled)

                Button("学校账号") {
                    openAccount()
                }
                .disabled(isPersonalBusy || account.isChanging)
            }
        }
        .task {
            if catalogModel.page == nil { await catalogModel.load() }
        }
        .onChange(of: tab) { _, nextTab in
            guard let section = nextTab.personalSection else { return }
            Task { await activatePersonalSection(section) }
        }
        .onChange(of: account.revision) { _, _ in personalModel.accountChanged() }
        .onChange(of: account.isChanging) { _, _ in personalModel.accountChanged() }
        .onDisappear {
            catalogModel.leave()
            personalModel.invalidate()
        }
        .sheet(
            item: Binding(get: { catalogModel.selected }, set: { if $0 == nil { catalogModel.closeGuide() } }),
            onDismiss: {
                if let url = pendingOfficial {
                    pendingOfficial = nil
                    openOfficial(url)
                }
            }
        ) { item in
            StationGuideView(model: catalogModel, item: item) { url in
                pendingOfficial = url
                catalogModel.closeGuide()
            }
        }
        .sheet(item: Binding(get: { personalModel.webLogin }, set: { _ in })) { attempt in
            NavigationStack {
                SchoolWebView(
                    attempt: attempt,
                    onFailure: { issue in personalModel.webFailed(webID: attempt.id, issue: issue) }
                ) { landing, cookies in
                    await personalModel.complete(webID: attempt.id, landing: landing, cookies: cookies)
                }
                .overlay {
                    if personalModel.phase == .verifying {
                        VerificationOverlay(title: "正在验证校方会话")
                    }
                }
                .navigationTitle("e站通校方登录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { personalModel.cancel(webID: attempt.id) }
                    }
                }
            }
            .onDisappear { personalModel.cancel(webID: attempt.id) }
            .interactiveDismissDisabled(personalModel.phase == .verifying)
        }
    }

    private var personalStatusBar: some View {
        PocketCard(usesGlass: false) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(personalStatusText)
                        .font(.subheadline.weight(.medium))
                    if tab == .services {
                        Text("公开目录可直接浏览；个人办件需校方登录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("数据来自本次校方登录的账号，离开页面后清除。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("学校网页") {
                    personalModel.invalidate()
                    openOfficial(catalogModel.officialURL)
                }
                .pocketSecondaryButton()

                if personalModel.phase == .authorized && personalModel.canPresent {
                    Button("结束授权", role: .destructive) {
                        personalModel.invalidate()
                    }
                    .pocketSecondaryButton(tint: .red)
                } else if personalModel.canUseAccount && personalModel.phase == .signedOut {
                    Button(personalModel.presentedIssue != nil ? "重试登录" : "登录") {
                        let targetSection = tab.personalSection ?? .pending
                        personalModel.selectSection(targetSection)
                        Task { await personalModel.begin() }
                    }
                    .pocketPrimaryButton()
                    .disabled(isPersonalBusy)
                }
            }
        }
    }

    private var personalStatusText: String {
        if account.isChanging { return "账号正在切换" }
        if personalModel.phase == .opening || personalModel.phase == .verifying { return "登录中…" }
        if personalModel.phase == .authorized && personalModel.canPresent { return "个人办件已登录" }
        if personalModel.presentedIssue != nil { return "个人办件登录失败" }
        if account.hasSavedAccount { return "尚未同步个人办件" }
        return "未登录"
    }

    @ViewBuilder
    private var servicesContent: some View {
        HStack {
            TextField("搜索事项名称或部门", text: $query)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.search)
                .onSubmit { catalogModel.search(query) }
            Button("搜索") { catalogModel.search(query) }
                .pocketPrimaryButton()
                .disabled(catalogModel.loading)
        }
        if catalogModel.loading {
            ProgressView(catalogModel.page == nil ? "正在加载目录" : "正在刷新目录")
        }
        if let issue = catalogModel.catalogIssue {
            StatePanel(
                title: catalogModel.page == nil ? "目录加载失败" : "刷新失败，仍显示已有目录",
                detail: stationIssueDetail(issue),
                icon: "exclamationmark.circle",
                actionLabel: "重试"
            ) {
                Task { await catalogModel.load() }
            }
        }
        if let issue = catalogModel.searchIssue {
            StatePanel(
                title: "搜索失败",
                detail: issue == .invalidInput ? "搜索内容不能超过 40 个字符，请调整后重试。" : stationIssueDetail(issue),
                icon: "exclamationmark.circle"
            )
        }
        if let page = catalogModel.page {
            if page.items.isEmpty {
                StatePanel(
                    title: catalogModel.keyword.isEmpty ? "暂无公开事项" : "没有找到事项",
                    detail: catalogModel.keyword.isEmpty ? "学校目录当前没有可显示的事项。" : "试试其他事项名称或部门。",
                    icon: "magnifyingglass"
                )
            } else {
                Text("公开目录 · 第 \(page.page) 页 · 共 \(page.total) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(page.items) { item in
                    PocketCard(usesGlass: false) {
                        Button { Task { await catalogModel.open(item) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: item.name).font(.headline).foregroundStyle(.primary)
                                    Text(verbatim: "\(item.department ?? "部门未提供") · \(stationAccess(item.access))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if item.ambiguous { Text("事项可能存在歧义").font(.footnote).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Button("上一页") { catalogModel.search(catalogModel.keyword, page: page.page - 1) }
                    .disabled(page.page <= 1)
                Spacer()
                Text("第 \(page.page) 页 · 共 \(page.total) 项").font(.footnote)
                Spacer()
                Button("下一页") { catalogModel.search(catalogModel.keyword, page: page.page + 1) }
                    .disabled(!page.hasMore || page.page >= 50)
            }
        }
    }

    @ViewBuilder
    private func personalContent(_ section: StationPersonalSection) -> some View {
        if !personalModel.canUseAccount {
            StatePanel(
                title: "学校账号暂不可用",
                detail: "学校账号正在变更或无法读取，请稍后重试或前往学校账号设置。",
                icon: "person.crop.circle.badge.exclamationmark",
                actionLabel: "学校账号",
                action: openAccount
            )
        } else if personalModel.phase == .opening || personalModel.phase == .verifying {
            BusyPanel(title: personalModel.phase == .opening ? "正在准备校方会话" : "正在验证学校账号")
        } else if personalModel.phase == .authorized && personalModel.canPresent {
            if personalModel.loading {
                ProgressView("正在读取\(section.title)记录")
            }
            if personalModel.section == section, let page = personalModel.presentedPage {
                if !page.pageInRange {
                    StatePanel(
                        title: "本页已超出范围",
                        detail: "请回到第一页重新查看。",
                        icon: "tray",
                        actionLabel: "第一页"
                    ) {
                        Task { await personalModel.load(section, page: 1) }
                    }
                } else if page.total == 0 && page.page == 1 && page.completeForPage {
                    StatePanel(
                        title: "暂无\(section.title)记录",
                        detail: "本次校方登录的账号在此分类下没有记录。",
                        icon: "tray"
                    )
                } else {
                    if !page.completeForPage {
                        Text("本页结果可能不完整，请刷新重试。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.items) { item in
                        PocketCard(usesGlass: false) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: item.title).font(.headline)
                                if let status = item.status { Text(verbatim: status).font(.subheadline) }
                                if let node = item.currentNode { Text(verbatim: node).font(.subheadline) }
                                if let date = item.createdAt {
                                    Text(verbatim: date).font(.footnote).foregroundStyle(.secondary)
                                }
                                if item.thirdParty {
                                    Text("第三方事项").font(.footnote).foregroundStyle(.secondary)
                                }
                                if let progress = item.progress, let nodes = item.nodes {
                                    Text("进度 \(progress)% · \(nodes) 个节点").font(.footnote)
                                } else if section == .applications {
                                    Text("进度未知").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                HStack {
                    Button("上一页") { Task { await personalModel.load(section, page: page.page - 1) } }
                        .disabled(page.page <= 1 || personalModel.loading)
                    Spacer()
                    Text("第 \(page.page) 页 · 共 \(page.total) 项").font(.footnote)
                    Spacer()
                    Button("下一页") { Task { await personalModel.load(section, page: page.page + 1) } }
                        .disabled(!page.hasMore || page.page >= 50 || personalModel.loading)
                }
                if page.hasMore && page.page >= 50 {
                    Text("已到页数上限。").font(.footnote).foregroundStyle(.secondary)
                }
            } else if personalModel.presentedIssue == nil && !personalModel.loading {
                BusyPanel(title: "正在切换到\(section.title)")
            }
        } else if personalModel.presentedIssue == nil {
            StatePanel(
                title: "尚未同步\(section.title)",
                detail: account.hasSavedAccount
                    ? "点击下方按钮将使用已保存学校账号读取\(section.title)列表。"
                    : "可点击同步完成校方网页授权，或先在“学校账号”保存凭据。",
                icon: "person.crop.circle",
                actionLabel: "同步个人办件"
            ) {
                personalModel.selectSection(section)
                Task { await personalModel.begin() }
            }
        }

        if let issue = personalModel.presentedIssue {
            StatePanel(
                title: issue == .authRequired ? "授权已失效" : "个人记录读取失败",
                detail: issue == .authRequired ? "请重新同步个人办件，或在需要时更新学校账号。" : issue.detail,
                icon: "exclamationmark.circle",
                actionLabel: personalModel.phase == .authorized ? "重试" : "重新同步"
            ) {
                Task {
                    if personalModel.phase == .authorized {
                        await personalModel.load(section, page: personalModel.requestedPage)
                    } else {
                        personalModel.selectSection(section)
                        await personalModel.begin()
                    }
                }
            }
            .disabled(!personalModel.canUseAccount)
        }
    }

    private func activatePersonalSection(_ section: StationPersonalSection) async {
        guard personalModel.canUseAccount else { return }
        if personalModel.phase == .authorized && personalModel.canPresent {
            if personalModel.section != section || personalModel.presentedPage == nil {
                await personalModel.load(section, page: 1)
            }
        } else if personalModel.phase == .signedOut {
            personalModel.selectSection(section)
            if account.hasSavedAccount && personalModel.presentedIssue == nil {
                await personalModel.begin()
            }
        } else if personalModel.phase == .opening || personalModel.phase == .verifying {
            personalModel.selectSection(section)
        }
    }

    private func refreshActiveTab() {
        switch tab {
        case .services:
            Task { await catalogModel.load() }
        case .pending, .applications:
            guard let section = tab.personalSection else { return }
            Task {
                if personalModel.phase == .authorized && personalModel.canPresent {
                    await personalModel.load(section, page: personalModel.section == section ? (personalModel.presentedPage?.page ?? personalModel.requestedPage) : 1)
                } else if personalModel.phase == .signedOut {
                    personalModel.selectSection(section)
                    await personalModel.begin()
                }
            }
        }
    }
}

private struct StationGuideView: View {
    let model: EStationModel
    let item: StationItem
    let openOfficial: (URL) -> Void
    var body: some View {
        NavigationStack {
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    Button("打开学校官网") { openOfficial(model.officialURL) }
                    if model.guideLoading { ProgressView("正在加载办事指南") }
                    if let issue = model.guideIssue {
                        StatePanel(title: "指南加载失败", detail: stationIssueDetail(issue), icon: "exclamationmark.circle", actionLabel: "重试") {
                            Task { await model.retryGuide() }
                        }
                    }
                    if let g = model.guide {
                        Text(verbatim: g.title).font(.title2.bold())
                        if let department = g.department { Text(verbatim: department).foregroundStyle(.secondary) }
                        if g.ambiguous || item.ambiguous { Text("事项可能存在歧义，请在学校网页核对。").foregroundStyle(.secondary) }
                        section("事项说明", g.summary + (g.summaryTruncated ? "\n内容已截断，请查看学校网页。" : ""))
                        section("办理方式", stationAccess(g.access))
                        if let host = g.externalHost { section("关联网站", host) }
                        if let count = g.formCount { section("表单数量", String(count)) }
                        if !g.startNodes.isEmpty { section("发起方式", g.startNodes.joined(separator: "、")) }
                        section("办理地点", g.place)
                        section("办理时间", g.times)
                        section("收费类型", g.chargeType)
                        section("收费标准", g.charge)
                        Text("办理材料").font(.headline)
                        if g.materialsState == "MISSING" { Text("学校未提供材料信息。") }
                        else if g.materialsState == "EMPTY" { Text("学校列出的材料为空。") }
                        else {
                            ForEach(Array(g.materials.enumerated()), id: \.offset) { _, material in
                                Text(verbatim: "\(material.label)：\(material.value)\(material.truncated ? "（内容已截断）" : "")")
                            }
                        }
                        if g.materialsTruncated { Text("材料信息已截断，请查看学校网页。").foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("办事指南")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { model.closeGuide() } } }
        }
    }
    @ViewBuilder private func section(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty { VStack(alignment: .leading, spacing: 5) { Text(title).font(.headline); Text(verbatim: value) } }
    }
}

private func stationAccess(_ value: String) -> String {
    switch value {
    case "NATIVE_FORM": "在线表单"
    case "EXTERNAL": "外部网站"
    case "MINI_PROGRAM": "小程序"
    case "FORM_UNKNOWN": "表单办理方式待确认"
    case "GUIDE_ONLY": "办事指南"
    default: "办理方式待确认"
    }
}

private func stationIssueDetail(_ issue: PocketIssue) -> String {
    issue == .authRequired ? "请在学校 e站通网页完成授权并继续。" : issue.detail
}
