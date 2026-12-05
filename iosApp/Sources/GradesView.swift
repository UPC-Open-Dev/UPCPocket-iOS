import SwiftUI
import UPCPocketKit

struct GradesView: View {
    @Environment(SchoolAccountModel.self) private var account
    let openOfficial: () -> Void
    @State private var model = GradesModel()
    @State private var termKey = ""
    @State private var nature = ""
    @State private var bandKey = ""
    @State private var includedOnly = false
    @State private var showEmptyTerms = false

    private let bands = [("90–100", "SCORE_90_100"), ("80–89", "SCORE_80_89"),
                         ("70–79", "SCORE_70_79"), ("60–69", "SCORE_60_69"),
                         ("60 以下", "SCORE_BELOW_60")]

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                Text("成绩仅在本次授权期间保留，离开页面后清除。统计以已同步范围为准，具体口径请以学校为准。")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button("教务同步") {
                        Task {
                            guard !account.isChanging else { return }
                            bindAccount()
                            await model.start()
                        }
                    }.disabled(model.busy || account.isChanging)
                    Button("清除") { model.clear() }
                    Button("学校成绩网页", action: openOfficial)
                }
                if model.busy { ProgressView("正在同步成绩") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: gradesIssueDetail(issue), icon: "exclamationmark.circle")
                }
                if let report = model.presentedReport { results(report) }
                else if !model.busy && model.issue == nil {
                    StatePanel(title: "暂无成绩", detail: "选择教务同步；需要交互时在校方页面完成授权。", icon: "chart.bar")
                }
            }
        }
        .navigationTitle("成绩与学分")
        .sheet(item: Binding(get: { model.presentedAttempt }, set: { _ in })) { attempt in
            GradesLoginView(attempt: attempt, model: model)
                .interactiveDismissDisabled()
                .onDisappear { Task { await model.sheetDismissed(id: attempt.id) } }
        }
        .onAppear { bindAccount() }
        .onChange(of: account.revision) { _, revision in model.observeAccountRevision(revision) }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
        .onChange(of: model.filterGeneration) { _, _ in
            termKey = ""; nature = ""; bandKey = ""; includedOnly = false; showEmptyTerms = false
        }
    }

    private func bindAccount() {
        model.bindAccountState({ (account.revision, account.isChanging) },
                               token: { account.authorizationToken() },
                               credential: { account.hasSavedAccount ? try account.credentialForLogin() : nil })
    }

    @ViewBuilder private func results(_ report: GradesReport) -> some View {
        let selectedTerm = report.index.terms.first { "\($0.year)|\($0.term)" == termKey }
        let selectedBand = GradesBand.entries.first { $0.name == bands.first { $0.0 == bandKey }?.1 }
        let selection = report.select(year: selectedTerm?.year, term: selectedTerm?.term,
                                      nature: nature.isEmpty ? nil : nature, band: selectedBand,
                                      includedOnly: includedOnly)
        let natures = Array(Set(report.terms.flatMap { $0.rows }.map { $0.nature?.isEmpty == false ? $0.nature! : "性质未知" })).sorted()
        let visibleTerms = report.terms.filter { showEmptyTerms || !$0.rows.isEmpty }
        let hasSuccessfulScope = report.terms.contains { $0.state.name == "LOADED" && (selectedTerm == nil || ($0.term.year == selectedTerm?.year && $0.term.term == selectedTerm?.term)) }
        let incomplete = report.terms.contains { $0.state.name != "LOADED" }
        if incomplete { Text("部分学期未完成同步，未计入统计。请重新授权后重试。") .foregroundStyle(.secondary) }
        Toggle("显示无记录学期", isOn: $showEmptyTerms)
            .onChange(of: showEmptyTerms) { _, show in
                if !show && !report.terms.contains(where: { "\($0.term.year)|\($0.term.term)" == termKey && !$0.rows.isEmpty }) { termKey = "" }
            }
        Picker("学期", selection: $termKey) {
            Text("全部学期").tag("")
            ForEach(visibleTerms, id: \.self) { item in
                Text("\(item.term.year) · \(item.term.term)").tag("\(item.term.year)|\(item.term.term)")
            }
        }
        Picker("课程性质", selection: $nature) {
            Text("全部性质").tag("")
            ForEach(natures, id: \.self) { Text($0).tag($0) }
        }
        Picker("分段", selection: $bandKey) {
            Text("全部分段").tag("")
            ForEach(bands, id: \.0) { Text($0.0).tag($0.0) }
        }
        let summary = selection.summary
        if hasSuccessfulScope { PocketCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("范围统计").font(.headline)
                Text("已获 / 修读学分：\(summary.earnedCredits, specifier: "%.2f") / \(summary.attemptedCredits, specifier: "%.2f")")
                Text("计入 \(summary.includedCount) 门 · 待核 \(summary.pendingCount) 门 · 通过 \(summary.passedCount) 门")
                Text("加权均分：\(number(summary.weightedAverage)) · GPA：\(number(summary.gpa))")
                Text("必修均分：\(number(summary.requiredAverage)) · 必修 GPA：\(number(summary.requiredGpa)) · 通过率：\(percent(summary.passRate))")
                if summary.requiredPending { Text("必修课程存在待核记录") .foregroundStyle(.secondary) }
                Button(includedOnly ? "显示全部明细" : "查看计入统计的课程") { includedOnly.toggle() }
            }
        }
        } else { Text("当前范围没有成功同步的学期，无法计算统计。") .foregroundStyle(.secondary) }
        ForEach(visibleTerms, id: \.self) { result in
            let status = result.state.name == "LOADED" ? (result.rows.isEmpty ? "成功，无记录" : "已同步 \(result.rows.count) 门") : (result.state.name == "FAILED" ? "同步失败" : "未请求")
            let reason = result.error.map { $0.name == "AUTH_REQUIRED" ? "授权已结束，请重新授权" : PocketIssue(sharedCode: $0.name).title }
            Text("\(result.term.year) · \(result.term.term)：\(status)\(reason.map { " · \($0)" } ?? "")").font(.footnote).foregroundStyle(.secondary)
        }
        if hasSuccessfulScope && selection.rows.isEmpty { Text("当前范围没有课程记录").foregroundStyle(.secondary) }
        ForEach(selection.rows.map { GradeRow(value: $0) }) { item in
            let row = item.value
            PocketCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.name).font(.headline)
                    Text("\(row.term.year) · \(row.term.term) · \(row.nature ?? "性质未知")")
                    Text("成绩：\(row.scoreText ?? "未知") · 学分：\(row.creditsText ?? "未知")")
                    if let reason = row.pendingReason { Text("待核：\(reason)").foregroundStyle(.secondary) }
                }
            }
        }
    }
    private func number(_ value: KotlinDouble?) -> String { value.map { String(format: "%.2f", $0.doubleValue) } ?? "—" }
    private func percent(_ value: KotlinDouble?) -> String { value.map { String(format: "%.1f%%", $0.doubleValue * 100) } ?? "—" }
}

private struct GradesLoginView: View {
    let attempt: GradesAttempt
    let model: GradesModel
    @State private var issue: PocketIssue?
    @State private var pageID = UUID()
    var body: some View {
        NavigationStack {
            VStack {
                if let issue {
                    StatePanel(title: issue.title, detail: gradesIssueDetail(issue), icon: "exclamationmark.circle", actionLabel: "重新加载登录页") {
                        self.issue = nil; pageID = UUID()
                    }
                }
                SchoolWebView(attempt: attempt.web, onFailure: { issue = $0 }) { landing, cookies in
                    await model.complete(id: attempt.id, landing: landing, cookies: cookies)
                }.id(pageID)
                    .allowsHitTesting(!model.busy)
                    .accessibilityHidden(model.busy)
                    .overlay { if model.busy { VerificationOverlay(title: "正在验证成绩授权") } }
            }
            .navigationTitle("成绩授权")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.clear() } } }
        }
    }
}

private struct GradeRow: Identifiable {
    let value: GradesCourse
    var id: String { "\(value.term.year)|\(value.term.term)|\(value.ordinal)" }
}

private func gradesIssueDetail(_ issue: PocketIssue) -> String {
    issue == .authRequired ? "请重新进行成绩授权，或打开学校成绩网页。" : issue.detail
}
