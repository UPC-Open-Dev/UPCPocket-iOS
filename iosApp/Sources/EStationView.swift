import SwiftUI

struct EStationView: View {
    let openOfficial: (URL) -> Void
    @State private var model: EStationModel
    @State private var query = ""
    @State private var pendingOfficial: URL?

    init(model: EStationModel? = nil, openOfficial: @escaping (URL) -> Void) {
        _model = State(initialValue: model ?? EStationModel())
        self.openOfficial = openOfficial
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    TextField("搜索事项名称或部门", text: $query)
                        .submitLabel(.search)
                        .onSubmit { model.search(query) }
                    Button("搜索") { model.search(query) }
                }
                NavigationLink("待处理与在办") { EStationPersonalView(openOfficial: openOfficial) }
                HStack {
                    Button("刷新目录") { Task { await model.load() } }.disabled(model.loading)
                    Button("打开学校 e站通") { openOfficial(model.officialURL) }
                }
                if model.loading { ProgressView(model.page == nil ? "正在加载目录" : "正在刷新目录") }
                if let issue = model.catalogIssue {
                    StatePanel(title: model.page == nil ? "目录加载失败" : "刷新失败，仍显示已有目录",
                               detail: stationIssueDetail(issue), icon: "exclamationmark.circle", actionLabel: "重试") {
                        Task { await model.load() }
                    }
                }
                if let issue = model.searchIssue {
                    StatePanel(title: "搜索失败", detail: issue == .invalidInput ? "搜索内容不能超过 40 个字符，请调整后重试。" : stationIssueDetail(issue),
                               icon: "exclamationmark.circle")
                }
                if let page = model.page {
                    if page.items.isEmpty {
                        StatePanel(title: model.keyword.isEmpty ? "暂无公开事项" : "没有找到事项",
                                   detail: model.keyword.isEmpty ? "学校目录当前没有可显示的事项。" : "试试其他事项名称或部门。", icon: "magnifyingglass")
                    } else {
                        ForEach(page.items) { item in
                            PocketCard {
                                Button { Task { await model.open(item) } } label: {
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
                        Button("上一页") { model.search(model.keyword, page: page.page - 1) }.disabled(page.page <= 1)
                        Spacer()
                        Text("第 \(page.page) 页 · 共 \(page.total) 项").font(.footnote)
                        Spacer()
                        Button("下一页") { model.search(model.keyword, page: page.page + 1) }.disabled(!page.hasMore || page.page >= 50)
                    }
                }
            }
        }
        .navigationTitle("e站通")
        .task { if model.page == nil { await model.load() } }
        .onDisappear { model.leave() }
        .sheet(item: Binding(get: { model.selected }, set: { if $0 == nil { model.closeGuide() } }), onDismiss: {
            if let url = pendingOfficial { pendingOfficial = nil; openOfficial(url) }
        }) { item in
            StationGuideView(model: model, item: item) { url in pendingOfficial = url; model.closeGuide() }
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
                    Button("打开学校 e站通") { openOfficial(model.officialURL) }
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
