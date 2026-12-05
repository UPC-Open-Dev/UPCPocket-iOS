import SwiftUI

struct JwxtExamsView: View {
    @Environment(SchoolAccountModel.self) private var account
    let openOfficial: () -> Void
    @State private var model = JwxtExamsModel()
    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("考试安排").font(.headline)
                        Text("登录并核对本人身份后，选择学期和考试类别查询。") .font(.footnote).foregroundStyle(.secondary)
                        Button("同步教务") { Task { await model.sync(account: account) } }.disabled(model.busy || account.isChanging)
                        Button("打开教务官网", action: openOfficial)
                    }
                }
                if model.busy { BusyPanel(title: "正在读取教务数据") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: issue == .authRequired ? (account.hasSavedAccount ? "需要校方验证。可打开教务官网；返回后请主动重新同步。" : "请先在设置中保存学校账号。") : issue.detail, icon: "exclamationmark.circle")
                }
                if let options = model.visibleOptions {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("学期", selection: Binding(get: { model.term }, set: { model.select(term: $0, category: model.category) })) {
                                ForEach(options.terms) { Text($0.title).tag($0.id) }
                            }.disabled(model.busy)
                            Picker("考试类别", selection: Binding(get: { model.category }, set: { model.select(term: model.term, category: $0) })) {
                                ForEach(options.categories) { Text($0.title).tag($0.id) }
                            }.disabled(model.busy)
                            Button("查询考试") { Task { await model.query() } }.disabled(model.busy || model.term.isEmpty || model.category.isEmpty)
                        }
                    }
                    if let rows = model.visibleRows {
                        if rows.isEmpty { StatePanel(title: "暂无考试安排", detail: "该学期和类别没有考试记录。", icon: "calendar") }
                        ForEach(rows) { row in
                            PocketCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(row.title).font(.headline)
                                    if !row.time.isEmpty { LabeledContent("考试时间", value: row.time) }
                                    if !row.location.isEmpty { LabeledContent("考场", value: row.location) }
                                    ForEach(row.details) { detail in LabeledContent(detail.label, value: detail.value) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("教务考试")
        .onChange(of: account.revision) { _, _ in model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
    }
}
