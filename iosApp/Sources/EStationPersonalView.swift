import SwiftUI

struct EStationPersonalView: View {
    @Environment(SchoolAccountModel.self) private var account
    let openOfficial: (URL) -> Void
    var body: some View { EStationPersonalScreen(account: account, openOfficial: openOfficial) }
}

private struct EStationPersonalScreen: View {
    @Environment(SchoolAccountModel.self) private var account
    @State private var model: EStationPersonalModel
    let openOfficial: (URL) -> Void
    init(account: SchoolAccountModel, openOfficial: @escaping (URL) -> Void) {
        _model = State(initialValue: EStationPersonalModel(account: account))
        self.openOfficial = openOfficial
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                Text("数据来自本次校方登录的账号，关闭本页后清除。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("打开学校 e站通") {
                    model.invalidate()
                    openOfficial(URL(string: "https://service.upc.edu.cn/")!)
                }
                if model.phase == .signedOut {
                    StatePanel(title: "尚未授权", detail: "请主动打开校方登录页面；可以手动输入账号，或选择填入本机保存的账号。", icon: "person.crop.circle", actionLabel: "打开校方登录") {
                        Task { await model.begin() }
                    }
                    .disabled(!model.canUseAccount)
                    if !model.canUseAccount { Text("学校账号正在变更或无法读取，请稍后重试。") }
                } else if model.phase == .opening {
                    ProgressView("正在打开校方登录")
                } else if model.phase == .authorized && model.canPresent {
                    Button("结束本次授权", role: .destructive) { model.invalidate() }
                    Picker("记录", selection: Binding(get: { model.section }, set: { section in
                        Task { await model.load(section, page: 1) }
                    })) {
                        ForEach(StationPersonalSection.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    if model.loading { ProgressView("正在读取个人记录") }
                    if let page = model.presentedPage {
                        if !page.pageInRange {
                            StatePanel(title: "本页已超出范围", detail: "请回到第一页重新查看。", icon: "tray", actionLabel: "第一页") {
                                Task { await model.load(model.section, page: 1) }
                            }
                        } else if page.total == 0 && page.page == 1 && page.completeForPage {
                            StatePanel(title: "暂无记录", detail: "本次校方登录的账号在此分类下没有记录。", icon: "tray")
                        } else {
                            if !page.completeForPage { Text("本页结果可能不完整，请刷新重试。 ").font(.footnote).foregroundStyle(.secondary) }
                            ForEach(page.items) { item in
                                PocketCard {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: item.title).font(.headline)
                                        if let status = item.status { Text(verbatim: status).font(.subheadline) }
                                        if let node = item.currentNode { Text(verbatim: node).font(.subheadline) }
                                        if let date = item.createdAt { Text(verbatim: date).font(.footnote).foregroundStyle(.secondary) }
                                        if item.thirdParty { Text("第三方事项").font(.footnote).foregroundStyle(.secondary) }
                                        if let progress = item.progress, let nodes = item.nodes {
                                            Text("进度 \(progress)% · \(nodes) 个节点").font(.footnote)
                                        } else if model.section == .applications {
                                            Text("进度未知").font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        HStack {
                            Button("上一页") { Task { await model.load(model.section, page: page.page - 1) } }.disabled(page.page <= 1)
                            Spacer()
                            Text("第 \(page.page) 页 · 共 \(page.total) 项").font(.footnote)
                            Spacer()
                            Button("下一页") { Task { await model.load(model.section, page: page.page + 1) } }.disabled(!page.hasMore || page.page >= 50)
                        }
                        if page.hasMore && page.page >= 50 { Text("已到页数上限。 ").font(.footnote) }
                        Button("刷新") { Task { await model.load(model.section, page: page.page) } }
                    }
                }
                if let issue = model.presentedIssue {
                    StatePanel(title: issue == .authRequired ? "授权已失效" : "个人记录读取失败", detail: issue == .authRequired ? "请重新打开校方登录。" : issue.detail, icon: "exclamationmark.circle", actionLabel: model.phase == .authorized ? "重试" : "重新登录") {
                        Task {
                            if model.phase == .authorized { await model.load(model.section, page: model.requestedPage) }
                            else { await model.begin() }
                        }
                    }.disabled(!model.canUseAccount)
                }
            }
        }
        .navigationTitle("待处理与在办")
        .onChange(of: account.authorizationIdentity) { _, _ in model.accountChanged() }
        .onChange(of: account.revision) { _, _ in model.accountChanged() }
        .onChange(of: account.isChanging) { _, _ in model.accountChanged() }
        .onDisappear { model.invalidate() }
        .sheet(item: Binding(get: { model.webLogin }, set: { _ in })) { attempt in
            NavigationStack {
                SchoolWebView(attempt: attempt, onFailure: { issue in model.webFailed(webID: attempt.id, issue: issue) }) { landing, cookies in
                    await model.complete(webID: attempt.id, landing: landing, cookies: cookies)
                }
                .overlay { if model.phase == .verifying { VerificationOverlay(title: "正在验证校方会话") } }
                .navigationTitle("e站通校方登录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.cancel(webID: attempt.id) } } }
            }
            .onDisappear { model.cancel(webID: attempt.id) }
            .interactiveDismissDisabled(model.phase == .verifying)
        }
    }
}
