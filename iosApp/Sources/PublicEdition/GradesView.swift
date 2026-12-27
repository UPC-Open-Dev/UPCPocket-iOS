import SwiftUI
import UPCPocketKit

struct GradesView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(SchoolAccountModel.self) private var account
    let model: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let openCurriculum: () -> Void
    @State private var termKey = ""
    @State private var nature = ""
    @State private var bandKey = ""
    @State private var includedOnly = false
    @State private var showEmptyTerms = false
    @State private var showDetails = false
    @State private var derivedCache = GradesPresentationCache()

    @MainActor
    init(
        model: GradesModel? = nil,
        curriculumTarget: CurriculumTargetStore? = nil,
        openCurriculum: @escaping () -> Void = {}
    ) {
        self.model = model ?? GradesModel()
        self.curriculumTarget = curriculumTarget ?? CurriculumTargetStore()
        self.openCurriculum = openCurriculum
    }

    var body: some View {
        let currentQuery = derivedQuery
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 16) {
                cacheHeaderNotice
                ClosedSourceNotice()
                if model.saveIssue != nil {
                    PocketCard {
                        Text("本次同步结果已在当前页面显示，但写入本机加密缓存失败，请检查可用存储空间后重试。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if let issue = model.issue {
                    StatePanel(title: issue.title, detail: gradesIssueDetail(issue), icon: "exclamationmark.circle")
                }
                if let cached = derivedCache.latest, cached.query.isSameReport(as: currentQuery) {
                    results(cached, matching: currentQuery)
                } else if model.restoringCache || model.presentedReport != nil {
                    PocketDelayedLoader(isLoading: true) { PocketGradesSkeleton() }
                } else if model.cacheStatus == .unreadable && !model.busy && model.issue == nil {
                    StatePanel(
                        title: "本机成绩缓存无法读取",
                        detail: "旧缓存可能已损坏或本机密钥已失效，可清除损坏缓存。",
                        icon: "lock.trianglebadge.exclamationmark",
                        actionLabel: "清除缓存"
                    ) {
                        Task { await model.clearCache() }
                    }
                } else if !model.busy && model.issue == nil {
                    StatePanel(title: "暂无成绩", detail: "本机尚无可用的成绩快照。", icon: "chart.bar")
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("我的培养方案进度").font(.headline)
                        CurriculumProgressSummaryView(
                            targetStore: curriculumTarget,
                            gradesModel: model,
                            onOpenTargetSelection: openCurriculum
                        )
                    }
                }
            }
        }
        .navigationTitle("成绩与学分")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.busy {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在同步成绩")
                } else {
                    Menu {
                        Button(account.hasSavedAccount ? "清除缓存" : "清除", role: .destructive) {
                            Task { await model.clearCache() }
                        }
                        .disabled(model.busy || model.restoringCache)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多操作")
                }
            }
        }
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
            termKey = ""
            nature = ""
            bandKey = ""
            includedOnly = false
            showEmptyTerms = false
            showDetails = false
        }
        .task(id: currentQuery) {
            let query = currentQuery
            guard !Task.isCancelled, query == derivedQuery else { return }
            guard let report = model.presentedReport else {
                derivedCache = GradesPresentationCache()
                return
            }
            guard derivedCache.matching(query) == nil else { return }
            let natures = derivedCache.latest.flatMap { $0.query.isSameReport(as: query) ? $0.natures : nil }
            let data = await GradesPresentationWorker.shared.compute(
                query, report: ImmutableGradesReport(value: report), knownNatures: natures
            )
            guard !Task.isCancelled else { return }
            derivedCache.store(data, for: derivedQuery)
        }
    }

    private var derivedQuery: GradesPresentationQuery {
        GradesPresentationQuery(
            reportID: model.presentedReport.map(ObjectIdentifier.init),
            generation: model.filterGeneration, termKey: termKey, nature: nature, bandKey: bandKey,
            includedOnly: includedOnly, showDetails: showDetails
        )
    }

    @ViewBuilder
    private var cacheHeaderNotice: some View {
        let termCount = model.presentedReport?.terms.count ?? 0
        let courseCount = model.presentedReport?.terms.reduce(0) { $0 + $1.rows.count } ?? 0
        VStack(alignment: .leading, spacing: 6) {
            if model.presentedReport != nil {
                HStack(spacing: 8) {
                    Text("离线快照")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(scheme == .dark ? Color.white : appearance.resolvedAccentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            scheme == .dark ? appearance.resolvedSelectionColor.opacity(0.65) : appearance.resolvedAccentColor.opacity(0.14),
                            in: Capsule()
                        )
                    Text("\(termCount) 个学期 · \(courseCount) 门课程")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if account.hasSavedAccount, case .ready(let savedAt, let incomplete) = model.cacheStatus {
                let suffix = (incomplete || model.hasRetainedTerms) ? " · 部分学期未完整同步" : ""
                Text("更新于 \(Self.syncDateFormatter.string(from: Date(timeIntervalSince1970: Double(savedAt) / 1000.0)))\(suffix)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("仅使用本机加密快照，切换或删除账号时自动清除。")
                    .font(.footnote)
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

    @ViewBuilder private func results(_ derived: GradesDerivedData, matching query: GradesPresentationQuery) -> some View {
        let natures = derived.natures ?? []
        let visibleTerms = derived.terms.filter { showEmptyTerms || $0.hasCourses }
        let emptyCount = derived.terms.filter { !$0.hasCourses }.count
        let incomplete = derived.incomplete
        if incomplete || (!model.presentsWebReport && model.hasRetainedTerms) {
            Text(model.presentsWebReport
                 ? "部分学期未完成同步。请重新授权后重试。"
                 : "部分学期未完成同步，未计入统计或沿用此前本机缓存。请重新授权后重试。")
                .foregroundStyle(.secondary)
        }
        HStack {
            PocketSectionLabel("学期")
            Spacer()
            if emptyCount > 0 || showEmptyTerms {
                Button(showEmptyTerms ? "隐藏无记录学期" : "显示无记录学期 (\(emptyCount))") {
                    showEmptyTerms.toggle()
                    if !showEmptyTerms, !termKey.isEmpty,
                       !derived.terms.contains(where: { $0.id == termKey && $0.hasCourses }) {
                        selectTerm("")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(appearance.resolvedAccentColor)
            }
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                termButton("全部学期", key: "")
                ForEach(visibleTerms) { item in
                    termButton(item.title, key: item.id)
                }
            }
            .pocketGlassGroup()
        }
        .pocketHorizontalScrollFade()
        let current = derivedCache.matching(query)
        let rowCount = current?.gradeRows.count ?? derived.gradeRows.count
        currentResults(current, rowCount: rowCount, visibleTerms: visibleTerms, natures: natures, naturesLoaded: derived.natures != nil)
    }

    @ViewBuilder
    private func currentResults(_ current: GradesDerivedData?, rowCount: Int, visibleTerms: [GradeTermRow], natures: [String], naturesLoaded: Bool) -> some View {
        let summary = current?.summary
        if current?.hasSuccessfulScope == false {
            Text("当前范围没有成功同步的学期，无法计算统计。").foregroundStyle(.secondary)
        } else {
            PocketUniformGrid(mode: .fixed(textSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                metricCard(number(summary?.gpa), title: "总 GPA",
                           detail: summary.map { "均分 \(number($0.weightedAverage))" } ?? "正在更新成绩",
                           emphasize: true)
                metricCard(number(summary?.earnedCredits), title: "已获学分",
                           detail: summary.map { "修读 \(number($0.attemptedCredits))" } ?? " ")
                metricCard(number(summary?.requiredGpa), title: "必修 GPA",
                           detail: summary.map { $0.requiredPending ? "存在待核记录" : "学分加权" } ?? " ",
                           emphasize: true)
                metricCard(percent(summary?.passRate), title: "通过率",
                           detail: summary.map { "\($0.passedCount)/\($0.includedCount) 门" } ?? " ")
            }
        }
        PocketSegmentedControl(
            [
                .init(option: false, title: "成绩总览"),
                .init(option: true, title: "课程明细"),
            ],
            selection: Binding(get: { showDetails }, set: { details in
                guard showDetails != details else { return }
                showDetails = details
                resetCourseFilters()
            }),
            showCheckmark: true
        )
        if showDetails {
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                Menu {
                    Picker("课程性质", selection: $nature) {
                        Text("全部性质").tag("")
                        ForEach(natures, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    Text(nature.isEmpty ? "全部性质" : nature)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(nature.isEmpty ? Color.primary : appearance.resolvedAccentColor)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.8) }
                }
                .disabled(!naturesLoaded)
                Menu {
                    Picker("分段", selection: $bandKey) {
                        Text("全部分段").tag("")
                        ForEach(GradesDerivedData.bands, id: \.0) { Text($0.0).tag($0.0) }
                    }
                } label: {
                    Text(bandKey.isEmpty ? "全部分段" : bandKey)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(bandKey.isEmpty ? Color.primary : appearance.resolvedAccentColor)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.8) }
                }
                PocketChip(title: "仅看计入统计", selected: includedOnly, horizontalPadding: 14) {
                    includedOnly.toggle()
                }
            }
        }
        if showDetails {
            if let current, current.hasSuccessfulScope && current.gradeRows.isEmpty {
                let hasFilter = !nature.isEmpty || !bandKey.isEmpty || includedOnly
                StatePanel(
                    title: "当前筛选下没有课程",
                    detail: hasFilter ? "可重置筛选条件查看全部课程。" : "该学期暂无课程成绩记录。",
                    icon: "line.3.horizontal.decrease.circle",
                    actionLabel: hasFilter ? "重置筛选" : nil
                ) {
                    resetCourseFilters()
                }
            }
            // Preserve the lazy list's footprint while filtering. Only the matching
            // query can supply text or accessibility content for these stateless rows.
            ForEach(0..<rowCount, id: \.self) { index in
                let row = current?.gradeRows[index]
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row?.name ?? " ").font(.headline)
                        Text(row?.termAndNature ?? " ")
                        Text(row?.scoreAndCredits ?? " ")
                        if let reason = row?.pendingReason { Text("待核：\(reason)").foregroundStyle(.secondary) }
                    }
                }
                .accessibilityHidden(row == nil)
            }
        } else if let derived = current, let summary {
            if derived.hasSuccessfulScope {
                Text("成绩分布").font(.headline)
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(derived.bandSummaries) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(item.label); Spacer(); Text("\(item.includedCount) 门") }
                                ProgressView(value: summary.attemptedCredits > 0 ? item.attemptedCredits / summary.attemptedCredits : 0)
                                Text(String(format: "%.2f 学分", item.attemptedCredits)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if summary.pendingCount > 0 {
                    Text("\(summary.pendingCount) 门课程待核，未计入统计。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text("学期").font(.headline)
            ForEach(visibleTerms) { term in
                PocketCard(usesGlass: false) { Text(term.statusText) }
            }
        }
    }
    private func resetCourseFilters() {
        nature = ""
        bandKey = ""
        includedOnly = false
    }

    private func selectTerm(_ key: String) {
        termKey = key
        resetCourseFilters()
    }

    private func termButton(_ title: String, key: String) -> some View {
        PocketChip(title: title, selected: termKey == key) { selectTerm(key) }
    }
    private func metricCard(_ value: String, title: String, detail: String, emphasize: Bool = false) -> some View {
        PocketCard(fillHeight: true, contentAlignment: .topLeading) {
            VStack(alignment: .leading, spacing: 6) {
                Text(value)
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .foregroundStyle(emphasize ? appearance.resolvedAccentColor : Color.primary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    private func number(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "—" }
    private func percent(_ value: Double?) -> String { value.map { String(format: "%.1f%%", $0 * 100) } ?? "—" }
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

struct GradeRow: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let termAndNature: String
    let scoreAndCredits: String
    let pendingReason: String?

    init(_ course: GradesCourse) {
        let year = course.term.year
        let term = course.term.term
        id = "\(year)|\(term)|\(course.ordinal)"
        name = course.name
        termAndNature = "\(year) · \(term) · \(course.nature ?? "性质未知")"
        scoreAndCredits = "成绩：\(course.scoreText ?? "未知") · 学分：\(course.creditsText ?? "未知")"
        pendingReason = course.pendingReason
    }
}

struct GradeTermRow: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let statusText: String
    let hasCourses: Bool
    let loaded: Bool

    init(_ result: GradesTermResult) {
        let year = result.term.year
        let term = result.term.term
        let count = result.rows.count
        id = "\(year)|\(term)"
        title = "\(year) · \(term)"
        hasCourses = count > 0
        let state = result.state.name
        loaded = state == "LOADED"
        let status = loaded ? (count == 0 ? "成功，无记录" : "已同步 \(count) 门") : (state == "FAILED" ? "同步失败" : "未请求")
        let reason = result.error.map { $0.name == "AUTH_REQUIRED" ? "授权已结束，请重新授权" : PocketIssue(sharedCode: $0.name).title }
        statusText = "\(title)：\(status)\(reason.map { " · \($0)" } ?? "")"
    }
}

struct GradesBandSummary: Identifiable, Sendable {
    let id: String
    let label: String
    let includedCount: Int
    let attemptedCredits: Double
}

struct GradesSummaryValue: Sendable {
    let gpa: Double?
    let weightedAverage: Double?
    let earnedCredits: Double
    let attemptedCredits: Double
    let requiredGpa: Double?
    let requiredPending: Bool
    let passRate: Double?
    let passedCount: Int
    let includedCount: Int
    let pendingCount: Int

    init(_ summary: GradesSummary) {
        gpa = summary.gpa?.doubleValue
        weightedAverage = summary.weightedAverage?.doubleValue
        earnedCredits = summary.earnedCredits
        attemptedCredits = summary.attemptedCredits
        requiredGpa = summary.requiredGpa?.doubleValue
        requiredPending = summary.requiredPending
        passRate = summary.passRate?.doubleValue
        passedCount = Int(summary.passedCount)
        includedCount = Int(summary.includedCount)
        pendingCount = Int(summary.pendingCount)
    }
}

struct GradesPresentationQuery: Equatable, Sendable {
    let reportID: ObjectIdentifier?
    let generation: Int
    let termKey: String
    let nature: String
    let bandKey: String
    let includedOnly: Bool
    let showDetails: Bool

    func isSameReport(as other: Self) -> Bool {
        reportID != nil && reportID == other.reportID && generation == other.generation
    }
}

struct GradesDerivedData: Sendable {
    static let bands = [("90–100", "SCORE_90_100"), ("80–89", "SCORE_80_89"),
                        ("70–79", "SCORE_70_79"), ("60–69", "SCORE_60_69"),
                        ("60 以下", "SCORE_BELOW_60")]

    let query: GradesPresentationQuery
    let summary: GradesSummaryValue
    let natures: [String]?
    let terms: [GradeTermRow]
    let hasSuccessfulScope: Bool
    let incomplete: Bool
    let gradeRows: [GradeRow]
    let bandSummaries: [GradesBandSummary]

    // Only report-wide controls may outlive a filter change.
    func matching(_ current: GradesPresentationQuery) -> Self? {
        query == current ? self : nil
    }
}

// A quick A → B → A change can reuse A without reformatting all courses.
// Both slots belong to the same immutable report and require an exact query.
struct GradesPresentationCache {
    private(set) var latest: GradesDerivedData?
    private var previous: GradesDerivedData?

    func matching(_ query: GradesPresentationQuery) -> GradesDerivedData? {
        latest?.matching(query) ?? previous?.matching(query)
    }

    mutating func store(_ result: GradesDerivedData, for query: GradesPresentationQuery) {
        guard result.query == query, query.reportID != nil else { return }
        previous = latest.flatMap { $0.query.isSameReport(as: query) ? $0 : nil }
        latest = result
    }
}

actor GradesPresentationWorker {
    static let shared = GradesPresentationWorker()

    func compute(
        _ query: GradesPresentationQuery, report wrapped: ImmutableGradesReport, knownNatures: [String]?
    ) -> GradesDerivedData {
        let report = wrapped.value
        let selected = report.index.terms.first { "\($0.year)|\($0.term)" == query.termKey }
        let results = report.terms
        let terms = results.map(GradeTermRow.init)
        let hasSuccessfulScope = terms.contains { $0.loaded && (selected == nil || $0.id == query.termKey) }
        let incomplete = terms.contains { !$0.loaded }
        if query.showDetails {
            let natures = knownNatures ?? courseNatures(in: results)
            let code = GradesDerivedData.bands.first { $0.0 == query.bandKey }?.1
            let band = GradesBand.entries.first { $0.name == code }
            let selection = report.select(
                year: selected?.year, term: selected?.term,
                nature: query.nature.isEmpty ? nil : query.nature, band: band, includedOnly: query.includedOnly
            )
            return GradesDerivedData(
                query: query, summary: GradesSummaryValue(selection.summary), natures: natures, terms: terms,
                hasSuccessfulScope: hasSuccessfulScope, incomplete: incomplete,
                gradeRows: selection.rows.map(GradeRow.init), bandSummaries: []
            )
        }

        let overview = report.overview(year: selected?.year, term: selected?.term)
        let bandSummaries = overview.bands.compactMap { total -> GradesBandSummary? in
            let code = total.band.name
            guard let label = GradesDerivedData.bands.first(where: { $0.1 == code })?.0 else { return nil }
            return GradesBandSummary(id: code, label: label, includedCount: Int(total.includedCount),
                                     attemptedCredits: total.attemptedCredits)
        }
        return GradesDerivedData(
            query: query, summary: GradesSummaryValue(overview.summary), natures: knownNatures, terms: terms,
            hasSuccessfulScope: hasSuccessfulScope, incomplete: incomplete, gradeRows: [], bandSummaries: bandSummaries
        )
    }
    private func courseNatures(in results: [GradesTermResult]) -> [String] {
        var natures = Set<String>()
        for result in results {
            for course in result.rows {
                let nature = course.nature ?? ""
                natures.insert(nature.isEmpty ? "性质未知" : nature)
            }
        }
        return natures.sorted()
    }
}

private func gradesIssueDetail(_ issue: PocketIssue) -> String {
    issue == .authRequired ? "请重新进行成绩授权，或打开学校成绩网页。" : issue.detail
}
