import SwiftUI
import UPCPocketKit

struct GradesView: View {
    @Environment(SchoolAccountModel.self) private var account
    let model: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let openCurriculum: () -> Void
    let openOfficial: () -> Void
    @State private var termKey = ""
    @State private var nature = ""
    @State private var bandKey = ""
    @State private var includedOnly = false
    @State private var showEmptyTerms = false
    @State private var showDetails = false
    @State private var derivedCache: GradesDerivedData?

    private let bands = [("90–100", "SCORE_90_100"), ("80–89", "SCORE_80_89"),
                         ("70–79", "SCORE_70_79"), ("60–69", "SCORE_60_69"),
                         ("60 以下", "SCORE_BELOW_60")]

    @MainActor
    init(
        model: GradesModel? = nil,
        curriculumTarget: CurriculumTargetStore? = nil,
        openCurriculum: @escaping () -> Void = {},
        openOfficial: @escaping () -> Void
    ) {
        self.model = model ?? GradesModel()
        self.curriculumTarget = curriculumTarget ?? CurriculumTargetStore()
        self.openCurriculum = openCurriculum
        self.openOfficial = openOfficial
    }

    var body: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 16) {
                cacheHeaderNotice
                HStack {
                    Button("教务同步") {
                        Task {
                            guard !account.isChanging else { return }
                            model.restore(account: account)
                            await model.start()
                        }
                    }.disabled(model.busy || account.isChanging)
                    Button(account.hasSavedAccount ? "清除缓存" : "清除") { model.clearCache() }
                        .disabled(model.busy)
                    Button("学校成绩网页", action: openOfficial)
                }
                if model.saveIssue != nil {
                    PocketCard {
                        Text("本次同步结果已在当前页面显示，但写入本机加密缓存失败，请检查可用存储空间后重试。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if model.busy { ProgressView("正在同步成绩") }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: gradesIssueDetail(issue), icon: "exclamationmark.circle")
                }
                if let report = model.presentedReport {
                    results(report)
                } else if model.cacheStatus == .unreadable && !model.busy && model.issue == nil {
                    StatePanel(
                        title: "本机成绩缓存无法读取",
                        detail: "旧缓存可能已损坏或本机密钥已失效，请重新“教务同步”或清除损坏缓存。",
                        icon: "lock.trianglebadge.exclamationmark",
                        actionLabel: "清除缓存"
                    ) {
                        model.clearCache()
                    }
                } else if !model.busy && model.issue == nil {
                    StatePanel(title: "暂无成绩", detail: "选择教务同步；需要交互时在校方页面完成授权。", icon: "chart.bar")
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("培养方案学分进度").font(.headline)
                        CurriculumProgressSummaryView(
                            targetStore: curriculumTarget,
                            gradesModel: model,
                            showSelectionButton: true,
                            onOpenTargetSelection: openCurriculum
                        )
                    }
                }
            }
        }
        .navigationTitle("成绩与学分")
        .sheet(item: Binding(get: { model.presentedAttempt }, set: { _ in })) { attempt in
            GradesLoginView(attempt: attempt, model: model)
                .interactiveDismissDisabled()
                .onDisappear { Task { await model.sheetDismissed(id: attempt.id) } }
        }
        .onAppear { restoreState() }
        .onChange(of: account.revision) { _, _ in restoreState() }
        .onChange(of: account.status) { _, _ in restoreState() }
        .onChange(of: account.isChanging) { _, changing in
            if changing { model.cancelActiveAttempt() } else { restoreState() }
        }
        .onDisappear {
            if account.hasSavedAccount && !account.isChanging {
                model.cancelActiveAttempt()
            } else {
                model.clear()
            }
        }
        .onChange(of: model.filterGeneration) { _, _ in
            termKey = ""; nature = ""; bandKey = ""; includedOnly = false; showEmptyTerms = false; showDetails = false
            refreshDerivedCache()
        }
        .onChange(of: termKey) { _, _ in refreshDerivedCache() }
        .onChange(of: nature) { _, _ in refreshDerivedCache() }
        .onChange(of: bandKey) { _, _ in refreshDerivedCache() }
        .onChange(of: includedOnly) { _, _ in refreshDerivedCache() }
        .onChange(of: showEmptyTerms) { _, _ in refreshDerivedCache() }
        .onChange(of: showDetails) { _, _ in
            nature = ""; bandKey = ""; includedOnly = false
            refreshDerivedCache()
        }
        .onAppear { refreshDerivedCache() }
    }

    private var derivedFilterKey: String {
        let reportToken = model.presentedReport.map { String(ObjectIdentifier($0).hashValue) } ?? "none"
        return "\(reportToken)|\(model.filterGeneration)|\(termKey)|\(nature)|\(bandKey)|\(includedOnly)|\(showEmptyTerms)|\(showDetails)"
    }

    private func refreshDerivedCache() {
        guard let report = model.presentedReport else {
            derivedCache = nil
            return
        }
        let key = derivedFilterKey
        if derivedCache?.key == key { return }
        derivedCache = GradesDerivedData.compute(
            key: key,
            report: report,
            termKey: termKey,
            nature: nature,
            bandKey: bandKey,
            includedOnly: includedOnly,
            showEmptyTerms: showEmptyTerms,
            showDetails: showDetails,
            bands: bands
        )
    }

    @ViewBuilder
    private var cacheHeaderNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if model.presentsWebReport || !account.hasSavedAccount {
                    Text("网页登录取得的成绩仅供本次查看，离开页面后清除。统计口径请以学校为准。")
                } else {
                    Text("使用已保存账号完成原生同步后，成绩会写入本机加密快照。切换或删除学校账号会清除快照。")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if !model.presentsWebReport, account.hasSavedAccount, case .ready(let savedAt, let incomplete) = model.cacheStatus {
                let suffix = (incomplete || model.hasRetainedTerms) ? " · 部分学期未完整同步" : ""
                Text("离线快照更新于 \(Self.syncDateFormatter.string(from: Date(timeIntervalSince1970: Double(savedAt) / 1000.0)))\(suffix)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func restoreState() {
        model.restore(account: account)
        curriculumTarget.restore(account: account)
    }

    private static let syncDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    @ViewBuilder private func results(_ report: GradesReport) -> some View {
        let derived = (derivedCache?.key == derivedFilterKey ? derivedCache : nil)
            ?? GradesDerivedData.compute(
                key: derivedFilterKey,
                report: report,
                termKey: termKey,
                nature: nature,
                bandKey: bandKey,
                includedOnly: includedOnly,
                showEmptyTerms: showEmptyTerms,
                showDetails: showDetails,
                bands: bands
            )
        let selection = derived.selection
        let natures = derived.natures
        let visibleTerms = derived.visibleTerms
        let hasSuccessfulScope = derived.hasSuccessfulScope
        let incomplete = derived.incomplete
        if incomplete || (!model.presentsWebReport && model.hasRetainedTerms) {
            Text(model.presentsWebReport
                 ? "部分学期未完成同步。请重新授权后重试。"
                 : "部分学期未完成同步，未计入统计或沿用此前本机缓存。请重新授权后重试。")
                .foregroundStyle(.secondary)
        }
        HStack {
            Text("学期").font(.headline)
            Spacer()
            Button(showEmptyTerms ? "隐藏无记录学期" : "显示无记录学期") { showEmptyTerms.toggle() }
        }
            .onChange(of: showEmptyTerms) { _, show in
                if !show && !report.terms.contains(where: { "\($0.term.year)|\($0.term.term)" == termKey && !$0.rows.isEmpty }) { termKey = "" }
            }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                termButton("全部学期", key: "")
                ForEach(visibleTerms, id: \.self) { item in
                    termButton("\(item.term.year) · \(item.term.term)", key: "\(item.term.year)|\(item.term.term)")
                }
            }
        }
        let summary = selection.summary
        if hasSuccessfulScope {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                metricCard(number(summary.gpa), title: "总 GPA", detail: "均分 \(number(summary.weightedAverage))")
                metricCard(String(format: "%.2f", summary.earnedCredits), title: "已获学分", detail: String(format: "修读 %.2f", summary.attemptedCredits))
                metricCard(number(summary.requiredGpa), title: "必修 GPA", detail: summary.requiredPending ? "存在待核记录" : "学分加权")
                metricCard(percent(summary.passRate), title: "通过率", detail: "\(summary.passedCount) / \(summary.includedCount) 门")
            }
        } else { Text("当前范围没有成功同步的学期，无法计算统计。") .foregroundStyle(.secondary) }
        Picker("成绩视图", selection: $showDetails) {
            Text("成绩总览").tag(false)
            Text("课程明细").tag(true)
        }
        .pickerStyle(.segmented)
        if showDetails {
            Picker("课程性质", selection: $nature) {
                Text("全部性质").tag("")
                ForEach(natures, id: \.self) { Text($0).tag($0) }
            }
            Picker("分段", selection: $bandKey) {
                Text("全部分段").tag("")
                ForEach(bands, id: \.0) { Text($0.0).tag($0.0) }
            }
            Toggle("仅看计入统计的课程", isOn: $includedOnly)
            if hasSuccessfulScope && selection.rows.isEmpty { Text("当前范围没有课程记录").foregroundStyle(.secondary) }
            ForEach(derived.gradeRows) { item in
                let row = item.value
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name).font(.headline)
                        Text("\(row.term.year) · \(row.term.term) · \(row.nature ?? "性质未知")")
                        Text("成绩：\(row.scoreText ?? "未知") · 学分：\(row.creditsText ?? "未知")")
                        if let reason = row.pendingReason { Text("待核：\(reason)").foregroundStyle(.secondary) }
                    }
                }
            }
        } else {
            if hasSuccessfulScope {
                Text("成绩分布").font(.headline)
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(derived.bandSummaries) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(item.label); Spacer(); Text("\(item.summary.includedCount) 门") }
                                ProgressView(value: summary.attemptedCredits > 0 ? item.summary.attemptedCredits / summary.attemptedCredits : 0)
                                Text(String(format: "%.2f 学分", item.summary.attemptedCredits)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if summary.pendingCount > 0 {
                    Text("\(summary.pendingCount) 门课程待核，未计入统计。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("学期").font(.headline)
            ForEach(visibleTerms, id: \.self) { result in
                let status = result.state.name == "LOADED" ? (result.rows.isEmpty ? "成功，无记录" : "已同步 \(result.rows.count) 门") : (result.state.name == "FAILED" ? "同步失败" : "未请求")
                let reason = result.error.map { $0.name == "AUTH_REQUIRED" ? "授权已结束，请重新授权" : PocketIssue(sharedCode: $0.name).title }
                PocketCard(usesGlass: false) { Text("\(result.term.year) · \(result.term.term)：\(status)\(reason.map { " · \($0)" } ?? "")") }
            }
        }
    }
    private func termButton(_ title: String, key: String) -> some View {
        let selected = termKey == key
        return Button(title) { termKey = key; nature = ""; bandKey = ""; includedOnly = false }
            .pocketPrimaryButton(tint: selected ? nil : Color.secondary.opacity(0.45))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func metricCard(_ value: String, title: String, detail: String) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(value).font(.title2.bold())
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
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

private struct GradesBandSummary: Identifiable {
    let id: String
    let label: String
    let summary: GradesSummary
}

private struct GradesDerivedData {
    let key: String
    let selection: GradesSelection
    let natures: [String]
    let visibleTerms: [GradesTermResult]
    let hasSuccessfulScope: Bool
    let incomplete: Bool
    let gradeRows: [GradeRow]
    let bandSummaries: [GradesBandSummary]

    static func compute(
        key: String,
        report: GradesReport,
        termKey: String,
        nature: String,
        bandKey: String,
        includedOnly: Bool,
        showEmptyTerms: Bool,
        showDetails: Bool,
        bands: [(String, String)]
    ) -> GradesDerivedData {
        let selectedTerm = report.index.terms.first { "\($0.year)|\($0.term)" == termKey }
        let selectedBand = GradesBand.entries.first { $0.name == bands.first { $0.0 == bandKey }?.1 }
        let selection = report.select(
            year: selectedTerm?.year,
            term: selectedTerm?.term,
            nature: nature.isEmpty ? nil : nature,
            band: selectedBand,
            includedOnly: includedOnly
        )
        let natures = showDetails
            ? Array(Set(report.terms.flatMap { $0.rows }.map { $0.nature?.isEmpty == false ? $0.nature! : "性质未知" })).sorted()
            : []
        let visibleTerms = report.terms.filter { showEmptyTerms || !$0.rows.isEmpty }
        let hasSuccessfulScope = report.terms.contains {
            $0.state.name == "LOADED" &&
                (selectedTerm == nil || ($0.term.year == selectedTerm?.year && $0.term.term == selectedTerm?.term))
        }
        let incomplete = report.terms.contains { $0.state.name != "LOADED" }
        let gradeRows = showDetails ? selection.rows.map { GradeRow(value: $0) } : []
        let bandSummaries: [GradesBandSummary] = (!showDetails && hasSuccessfulScope)
            ? bands.compactMap { label, code in
                guard let band = GradesBand.entries.first(where: { $0.name == code }) else { return nil }
                let summary = report.select(
                    year: selectedTerm?.year,
                    term: selectedTerm?.term,
                    nature: nil,
                    band: band,
                    includedOnly: true
                ).summary
                return GradesBandSummary(id: code, label: label, summary: summary)
            }
            : []
        return GradesDerivedData(
            key: key,
            selection: selection,
            natures: natures,
            visibleTerms: visibleTerms,
            hasSuccessfulScope: hasSuccessfulScope,
            incomplete: incomplete,
            gradeRows: gradeRows,
            bandSummaries: bandSummaries
        )
    }
}

private func gradesIssueDetail(_ issue: PocketIssue) -> String {
    issue == .authRequired ? "请重新进行成绩授权，或打开学校成绩网页。" : issue.detail
}
