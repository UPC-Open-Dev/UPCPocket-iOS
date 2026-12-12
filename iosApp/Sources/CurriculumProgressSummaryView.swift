import SwiftUI
import UPCPocketKit

struct CurriculumProgressSummaryView: View {
    let targetStore: CurriculumTargetStore
    let gradesModel: GradesModel
    let preloadedCatalog: CurriculumCatalog?
    let compactHeader: Bool
    let showSelectionButton: Bool
    let onOpenTargetSelection: (() -> Void)?
    let onOpenGrades: (() -> Void)?

    @State private var loadedCatalog: CurriculumCatalog?
    @State private var catalogLoadFailed = false
    @State private var entry: CurriculumCatalog.Entry?
    @State private var entryTargetKey: String?
    @State private var entryFailed = false
    @State private var detail: CurriculumCatalog.Detail?
    @State private var names: CurriculumCatalog.CourseNames?
    @State private var electives: CurriculumCatalog.Electives?
    @State private var detailFailed = false
    @State private var resolvedTargetKey: String?
    @State private var showReviewList = false
    @State private var progressMemo = ProgressMemo()

    private var activeCatalog: CurriculumCatalog? { preloadedCatalog ?? loadedCatalog }

    private var targetKey: String {
        guard let t = targetStore.target else { return "" }
        return "\(t.cohort)|\(t.collegeId)|\(t.majorId)|\(t.directionCode ?? "")"
    }

    init(
        targetStore: CurriculumTargetStore,
        gradesModel: GradesModel,
        catalog: CurriculumCatalog? = nil,
        compactHeader: Bool = false,
        showSelectionButton: Bool = true,
        onOpenTargetSelection: (() -> Void)? = nil,
        onOpenGrades: (() -> Void)? = nil
    ) {
        self.targetStore = targetStore
        self.gradesModel = gradesModel
        self.preloadedCatalog = catalog
        self.compactHeader = compactHeader
        self.showSelectionButton = showSelectionButton
        self.onOpenTargetSelection = onOpenTargetSelection
        self.onOpenGrades = onOpenGrades
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("仅基于本机已同步成绩缓存与公开培养方案估算，非教务系统官方毕业审核结论，请以教务系统执行计划为准")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.orange)

            if let storageIssue = targetStore.storageIssue {
                Text(storageIssue)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if let target = targetStore.target {
                targetBody(target)
            } else {
                Text("尚未设置培养方案目标")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if showSelectionButton {
                ViewThatFits(in: .horizontal) {
                    selectionButtons(vertical: false)
                    selectionButtons(vertical: true)
                }
            }
        }
        .task(id: targetKey) {
            await loadTargetDetail()
        }
    }

    private func selectionButtons(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let onOpenTargetSelection {
                Button(targetStore.target == nil ? "选择培养方案目标" : "更换培养方案目标", action: onOpenTargetSelection)
                    .fixedSize(horizontal: !vertical, vertical: false)
                    .pocketSecondaryButton()
            }
            if targetStore.target != nil {
                if let activeCatalog, let entry, entryTargetKey == targetKey {
                    NavigationLink {
                        CurriculumMajorView(
                            catalog: activeCatalog,
                            entry: entry,
                            grades: gradesModel,
                            curriculumTarget: targetStore,
                            openGrades: onOpenGrades
                        )
                    } label: {
                        Text("查看目标方案").fixedSize(horizontal: !vertical, vertical: false)
                    }
                    .pocketSecondaryButton()
                }
                Button("清除目标", role: .destructive) {
                    try? targetStore.clear()
                }
                .fixedSize(horizontal: !vertical, vertical: false)
                .pocketSecondaryButton(tint: .red)
            }
        }
    }

    @ViewBuilder
    private func targetBody(_ target: CurriculumTarget) -> some View {
        if activeCatalog != nil {
            if let entry, entryTargetKey == targetKey {
                let directionName = target.directionCode.flatMap { code in
                    detail?.directions.first { $0.code == code }?.name ?? code
                }
                if !compactHeader {
                    Text("目标：\(entry.cohort) 级 · \(entry.college.collegeName) · \(entry.major.majorName)\(directionName.map { " · \($0)" } ?? "")")
                        .font(.subheadline.weight(.semibold))
                }
                verificationNotice(entry.major)

                if entry.major.detailRef == nil || entry.major.detailStatus == "summary_only" {
                    Text("该方案只有摘要，暂无课程明细，无法计算课程进度。请核对官方原文。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if entry.major.additiveModules.isEmpty {
                        Text("原表未提供可分类的学分要求，请核对官方原文。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(entry.major.additiveModules.enumerated()), id: \.offset) { _, module in
                            Text("\(module.name)：要求 \(CurriculumCreditFormat.formatValueOrPending(module.minCredits))")
                                .font(.footnote)
                        }
                    }
                } else if detailFailed {
                    Text("培养方案课程明细读取失败，请重新选择目标或查看官方原文。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else if let detail, resolvedTargetKey == targetKey {
                    progressSection(entry: entry, detail: detail, target: target)
                } else {
                    ProgressView("正在读取培养方案明细")
                        .font(.footnote)
                }
            } else {
                if entryTargetKey != targetKey {
                    ProgressView("正在读取目标方案")
                        .font(.footnote)
                } else {
                    Text(entryFailed ? "培养方案资料读取失败。" : "未找到已选目标，请重新选择。")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } else if catalogLoadFailed {
            Text("随包培养方案目录读取失败，无法计算进度。")
                .font(.footnote)
                .foregroundStyle(.red)
        } else {
            ProgressView("正在读取培养方案目录")
                .font(.footnote)
        }
    }

    @ViewBuilder
    private func verificationNotice(_ major: CurriculumCatalog.Major) -> some View {
        let note = major.verificationNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String? = (note?.isEmpty == false ? note : nil)
            ?? (major.verificationStatus != "verified" ? "方案要求待核对，请查看官方原文。" : nil)
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func progressSection(
        entry: CurriculumCatalog.Entry,
        detail: CurriculumCatalog.Detail,
        target: CurriculumTarget
    ) -> some View {
        if entry.major.additiveModules.isEmpty {
            Text("原表未提供可分类的学分要求，请核对官方原文。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if let report = gradesModel.presentedAccountReport {
            let memoized = resolveProgress(entry: entry, detail: detail, target: target, report: report)
            let incomplete = memoized.incomplete
            if gradesModel.cacheStatus == .unreadable {
                Text("本机成绩缓存读取失败，以下进度使用上次已加载的成绩。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if incomplete {
                Text("成绩缓存不完整，以下结果可能缺少部分学期课程。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            let progress = memoized.progress
            if progress.categories.isEmpty && !entry.major.additiveModules.isEmpty {
                Text("无法可靠分类方案学分要求，请核对官方原文。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(progress.categories) { line in
                VStack(alignment: .leading, spacing: 4) {
                    let requiredText = line.required.map { CurriculumCreditFormat.format($0) } ?? "待核对"
                    let remainingText = line.remaining.map { CurriculumCreditFormat.format($0) } ?? "待核对"
                    Text("\(line.name)：已修 \(CurriculumCreditFormat.format(line.earned)) / 要求 \(requiredText) / 还需修读 \(remainingText) 学分")
                        .font(.footnote)
                    if let required = line.required, required > .zero {
                        let earnedDouble = NSDecimalNumber(decimal: line.earned).doubleValue
                        let requiredDouble = NSDecimalNumber(decimal: required).doubleValue
                        ProgressView(value: min(1.0, max(0.0, earnedDouble / requiredDouble)))
                    }
                }
            }
            if !progress.review.isEmpty {
                DisclosureGroup("未归类 / 待核对（\(progress.review.count) 门）", isExpanded: $showReviewList) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(progress.review) { grade in
                            let creditsText = grade.credits.map { " · \(CurriculumCreditFormat.format($0)) 学分" } ?? ""
                            Text("\(grade.name)\(creditsText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.footnote.weight(.medium))
            }
        } else {
            switch gradesModel.cacheStatus {
            case .unreadable:
                Text("本机成绩缓存无法解密或已损坏，请打开成绩页重新同步。")
                    .font(.footnote)
                    .foregroundStyle(.red)
                if let onOpenGrades {
                    Button("打开成绩页", action: onOpenGrades).pocketSecondaryButton()
                }
            case .missing, .idle:
                Text("暂无成绩缓存，请打开成绩页完成同步后查看学分进度。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let onOpenGrades {
                    Button("打开成绩页", action: onOpenGrades).pocketSecondaryButton()
                }
            case .ready:
                Text("成绩缓存不可用。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @MainActor
    private func loadTargetDetail() async {
        detailFailed = false
        entry = nil
        entryTargetKey = nil
        entryFailed = false
        detail = nil
        names = nil
        electives = nil
        resolvedTargetKey = nil
        guard let target = targetStore.target else { return }
        let currentCatalog: CurriculumCatalog
        if let active = activeCatalog {
            currentCatalog = active
        } else {
            do {
                let loaded = try await CurriculumCatalog.loadAsync()
                guard !Task.isCancelled else { return }
                loadedCatalog = loaded
                catalogLoadFailed = false
                currentCatalog = loaded
            } catch {
                if !Task.isCancelled { catalogLoadFailed = true }
                return
            }
        }
        let resolvedEntry: CurriculumCatalog.Entry?
        do {
            resolvedEntry = try await currentCatalog.resolveMajorAsync(
                cohort: target.cohort, collegeId: target.collegeId, majorId: target.majorId
            )
        } catch {
            guard !Task.isCancelled, targetStore.target == target else { return }
            entryFailed = true
            entryTargetKey = targetKey
            return
        }
        guard !Task.isCancelled, targetStore.target == target else { return }
        entry = resolvedEntry
        entryTargetKey = targetKey
        guard let entry = resolvedEntry,
              entry.major.detailRef != nil,
              entry.major.detailStatus != "summary_only" else { return }
        do {
            if let pair = try await currentCatalog.detailAsync(for: entry.major) {
                let loadedElectives = try? await currentCatalog.electivesAsync(for: target.cohort)
                guard !Task.isCancelled, targetStore.target == target else { return }
                detail = pair.0
                names = pair.1
                electives = loadedElectives
                resolvedTargetKey = targetKey
            } else {
                guard !Task.isCancelled, targetStore.target == target else { return }
                detail = nil
                detailFailed = true
                resolvedTargetKey = targetKey
            }
        } catch {
            if !Task.isCancelled { detailFailed = true }
        }
    }

    private func resolveProgress(
        entry: CurriculumCatalog.Entry,
        detail: CurriculumCatalog.Detail,
        target: CurriculumTarget,
        report: GradesReport
    ) -> (incomplete: Bool, progress: CurriculumCreditProgress) {
        let key = "\(target.cohort)|\(target.collegeId)|\(target.majorId)|\(target.directionCode ?? "")|\(detail.majorId)|\(names != nil)|\(electives != nil)|\(ObjectIdentifier(report).debugDescription)|\(gradesModel.hasRetainedTerms)"
        if let cached = progressMemo.value, progressMemo.key == key {
            return cached
        }
        let extracted = curriculumGrades(from: report)
        let incomplete = extracted.incomplete || gradesModel.hasRetainedTerms
        let progress = calculateCurriculumProgress(
            major: entry.major,
            detail: detail,
            catalog: names,
            generalElectives: electives,
            directionCode: target.directionCode,
            grades: extracted.courses
        )
        let computed = (incomplete: incomplete, progress: progress)
        progressMemo.key = key
        progressMemo.value = computed
        return computed
    }

    private final class ProgressMemo {
        var key: String?
        var value: (incomplete: Bool, progress: CurriculumCreditProgress)?
    }
}
