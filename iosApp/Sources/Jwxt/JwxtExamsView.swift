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
                        Button("同步教务") { Task { await model.sync(account: account) } }
                            .disabled(model.busy || account.isChanging)
                        Button("打开教务官网", action: openOfficial)
                    }
                }
                sections
                if model.busy { BusyPanel(title: "正在读取教务数据") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: issueDetail(issue), icon: "exclamationmark.circle")
                }
                if model.isAuthorized {
                    controls
                    results
                }
            }
        }
        .navigationTitle("教务系统")
        .onChange(of: account.revision) { _, _ in model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
    }

    private var sections: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ExamSection.allCases) { section in
                    Button {
                        Task { await model.open(section) }
                    } label: {
                        Text(section.rawValue)
                            .font(.subheadline.weight(model.section == section ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(model.section == section ? Color.accentColor.opacity(0.16) : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.section == section ? [.isSelected] : [])
                }
            }
        }
        .disabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("考试类别页面")
    }

    @ViewBuilder private var controls: some View {
        if let options = model.visibleOptions, model.section.usesTerm {
            PocketCard {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("学期", selection: Binding(get: { model.term }, set: { model.select(term: $0, category: model.category) })) {
                        ForEach(options.terms) { Text($0.title).tag($0.id) }
                    }
                    if model.section.usesCategory {
                        Picker("考试类别", selection: Binding(get: { model.category }, set: { model.select(term: model.term, category: $0) })) {
                            ForEach(options.categories) { Text($0.title).tag($0.id) }
                        }
                    }
                    Button("查询考试") { Task { await model.query() } }
                        .disabled(!model.canQuery)
                }
                .disabled(model.busy)
            }
        } else if model.section == .level {
            Button("查询等级考试") { Task { await model.query() } }
                .disabled(!model.canQuery)
        } else if !model.busy {
            Button("重新读取查询选项") { Task { await model.loadSelectedSection() } }
        }

        if model.section == .deferred {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Button("查询补考报名状态") { Task { await model.queryMakeupStatus() } }
                        .disabled(model.busy)
                    if let status = model.visibleMakeupStatus {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let rows = model.visibleRows {
            if rows.isEmpty {
                StatePanel(title: model.section.emptyTitle, detail: "教务系统未返回相关记录。", icon: "calendar")
            }
            ForEach(rows) { row in
                PocketCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.title).font(.headline)
                        ForEach(row.details) { detail in
                            LabeledContent(detail.label, value: detail.value)
                        }
                    }
                }
            }
        }
    }

    private func issueDetail(_ issue: PocketIssue) -> String {
        guard issue == .authRequired else { return issue.detail }
        return account.hasSavedAccount
            ? "请重新同步。校方要求验证时，可打开教务官网。"
            : "请先在设置中保存学校账号。"
    }
}
