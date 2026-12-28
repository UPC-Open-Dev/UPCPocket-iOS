import SwiftUI

struct JwxtExamsView: View {
    @Environment(SchoolAccountModel.self) private var account
    @Environment(\.diagnostics) private var diagnostics
    let openOfficial: () -> Void
    @State private var model = JwxtExamsModel()

    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Button("同步教务") { Task { await model.sync(account: account, diagnostics: diagnostics) } }
                            .pocketPrimaryButton()
                            .disabled(model.busy || account.isChanging || model.web != nil)
                        Button("打开教务官网", action: openOfficial)
                            .pocketSecondaryButton()
                    }
                }
                moduleMenu
                if model.busy && model.visibleGradeDetail == nil { BusyPanel(title: "正在读取教务数据") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: issueDetail(issue), icon: "exclamationmark.circle")
                }
                if model.area == .exams {
                    sections
                    if model.isAuthorized {
                        controls
                        results
                    }
                } else if model.area == .classrooms {
                    JwxtClassroomContent(model: model)
                } else {
                    JwxtAcademicContent(model: model)
                }
            }
        }
        .navigationTitle("教务系统")
        .onChange(of: account.revision) { _, _ in model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
        .sheet(item: Binding(get: { model.web }, set: { _ in })) { attempt in
            if let url = model.webURL(for: attempt) {
                JwxtVerificationSheet(
                    url: url,
                    allows: { model.allowsWeb($0, attempt: attempt) },
                    isCallback: { model.isWebCallback($0, attempt: attempt) },
                    onCancel: { model.cancelWebVerification() },
                    onCallback: { raw in Task { await model.callback(raw, webAttempt: attempt) } }
                )
                .interactiveDismissDisabled()
            }
        }
        .sheet(isPresented: Binding(get: { model.visibleGradeDetail != nil },
                                    set: { if !$0 { model.dismissGradeDetail() } })) {
            NavigationStack {
                PageScroll(maxWidth: 600) {
                    if let detail = model.visibleGradeDetail {
                        if let page = detail.page {
                            JwxtAcademicResults(page: page)
                        } else if let issue = detail.issue {
                            StatePanel(title: issue.title, detail: issue.detail, icon: "exclamationmark.circle")
                        } else {
                            BusyPanel(title: "正在读取成绩明细")
                        }
                    }
                }
                .navigationTitle("成绩明细")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { model.dismissGradeDetail() }
                    }
                }
            }
        }
    }

    private var moduleMenu: some View {
        PocketCard {
            Menu {
                ForEach(JwxtArea.allCases) { area in
                    Button {
                        Task { await model.openArea(area) }
                    } label: {
                        if model.area == area {
                            Label(area.rawValue, systemImage: "checkmark")
                        } else {
                            Text(area.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("教务模块")
                    Spacer()
                    Text(model.area.rawValue)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("教务模块")
            .accessibilityValue(model.area.rawValue)
            .accessibilityIdentifier("academic-module-menu")
            .disabled(model.busy || model.web != nil)
        }
    }

    private var sections: some View {
        SectionButtons(items: ExamSection.allCases, selected: model.section, title: "考试类别页面") { section in
            Task { await model.open(section) }
        }.disabled(model.busy)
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
                        .pocketPrimaryButton()
                        .disabled(!model.canQuery)
                }
                .disabled(model.busy)
            }
        } else if model.section == .level {
            Button("查询等级考试") { Task { await model.query() } }
                .pocketPrimaryButton()
                .disabled(!model.canQuery)
        } else if !model.busy {
            Button("重新读取查询选项") { Task { await model.loadSelectedSection() } }
                .pocketSecondaryButton()
        }

        if model.section == .deferred {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Button("查询补考报名状态") { Task { await model.queryMakeupStatus() } }
                        .pocketPrimaryButton()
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
        if issue == .invalidInput { return "请核对所选学期和查询范围。" }
        if issue == .storage { return "无法读取已保存的学校账号。可在设置中查看账号状态。" }
        guard issue == .authRequired else { return issue.detail }
        return account.hasSavedAccount
            ? "请重新同步。校方要求验证时，可打开教务官网。"
            : "请先在设置中保存学校账号。"
    }
}
