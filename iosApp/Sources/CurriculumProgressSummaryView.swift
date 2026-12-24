import SwiftUI
import UPCPocketKit

struct CurriculumProgressSummaryView: View {
    @Environment(SchoolAccountModel.self) private var account
    @Environment(\.toastCenter) private var toastCenter
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let targetStore: CurriculumTargetStore
    let gradesModel: GradesModel
    let preloadedCatalog: CurriculumCatalog?
    let compactHeader: Bool
    let showSelectionButton: Bool
    let onOpenTargetSelection: (() -> Void)?
    let onOpenGrades: (() -> Void)?

    @State private var loadedCatalog: CurriculumCatalog?
    @State private var catalogLoadFailed = false
    @State private var resolvedEntry: (key: String, entry: CurriculumCatalog.Entry)?
    @State private var detail: CurriculumCatalog.Detail?
    @State private var names: CurriculumCatalog.CourseNames?
    @State private var electives: CurriculumCatalog.Electives?
    @State private var detailFailed = false
    @State private var resolvedTargetKey: String?
    @State private var showReviewList = false
    @State private var showManualList = false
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
            if let target = targetStore.target {
                if let activeCatalog,
                   let resolvedEntry, resolvedEntry.key == targetKey {
                    NavigationLink {
                        CurriculumMajorView(
                            catalog: activeCatalog,
                            entry: resolvedEntry.entry,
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
            if let resolvedEntry, resolvedEntry.key == targetKey {
                let entry = resolvedEntry.entry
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
            } else if resolvedTargetKey == targetKey {
                Text("培养方案读取失败，未找到已选目标（可能随方案调整），请重新选择。")
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else {
                ProgressView("正在读取培养方案目录")
                    .font(.footnote)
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
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(progress.review) { grade in
                            reviewCourseRow(grade, categories: progress.categories, target: target)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.footnote.weight(.medium))
            }
            if !progress.manualAssignments.isEmpty {
                DisclosureGroup("已手动归类（\(progress.manualAssignments.count) 门）", isExpanded: $showManualList) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(progress.manualAssignments) { item in
                            manualAssignmentRow(item, categories: progress.categories, target: target)
                        }
                        if progress.manualAssignments.count > 1 {
                            Button("全部恢复未归类", role: .destructive) {
                                clearAllManualCategories()
                            }
                            .pocketSecondaryButton(tint: .red)
                            .disabled(account.isChanging)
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
        resolvedEntry = nil
        guard let target = targetStore.target else {
            detail = nil
            names = nil
            electives = nil
            resolvedTargetKey = nil
            return
        }
        let currentCatalog: CurriculumCatalog
        if let active = activeCatalog {
            currentCatalog = active
        } else {
            do {
                let loaded = try await CurriculumCatalog.openAsync()
                guard !Task.isCancelled else { return }
                loadedCatalog = loaded
                catalogLoadFailed = false
                currentCatalog = loaded
            } catch {
                if !Task.isCancelled { catalogLoadFailed = true }
                return
            }
        }
        do {
            let entry = try await currentCatalog.resolveMajorAsync(
                cohort: target.cohort, collegeId: target.collegeId, majorId: target.majorId
            )
            guard !Task.isCancelled, targetStore.target == target else { return }
            if let entry { resolvedEntry = (targetKey, entry) }
            guard let entry, entry.major.detailRef != nil, entry.major.detailStatus != "summary_only" else {
                detail = nil
                names = nil
                electives = nil
                resolvedTargetKey = targetKey
                return
            }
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
            guard !Task.isCancelled, targetStore.target == target else { return }
            detailFailed = true
            resolvedTargetKey = targetKey
        }
    }

    @ViewBuilder
    private func reviewCourseRow(
        _ grade: CurriculumGrade,
        categories: [CurriculumCreditProgressLine],
        target: CurriculumTarget
    ) -> some View {
        let hasValidCredits = grade.credits.map { $0 > .zero } ?? false
        let canClassify = hasValidCredits && !categories.isEmpty
        let metadata: String = {
            var parts: [String] = []
            if let credits = grade.credits {
                parts.append("\(CurriculumCreditFormat.format(credits)) 学分")
            }
            if let nature = grade.nature?.trimmingCharacters(in: .whitespacesAndNewlines), !nature.isEmpty {
                parts.append(nature)
            }
            return parts.joined(separator: " · ")
        }()
        let courseKey = curriculumManualCourseKey(for: grade)
        let info = VStack(alignment: .leading, spacing: 2) {
            Text(grade.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            if !metadata.isEmpty {
                Text(metadata)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !canClassify && !hasValidCredits {
                Text("缺少有效学分，暂无法归类")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        let menu = Group {
            if canClassify {
                Menu {
                    ForEach(categories) { line in
                        Button(line.name) {
                            assignManualCategory(
                                line.key,
                                categoryName: line.name,
                                courseKey: courseKey,
                                courseName: grade.name,
                                targetSnapshot: target
                            )
                        }
                    }
                } label: {
                    Label("归类", systemImage: "tag")
                }
                .pocketSecondaryButton()
                .disabled(account.isChanging)
                .accessibilityLabel("为\(grade.name)选择归类")
            }
        }
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                info
                menu
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 8) {
                info
                Spacer(minLength: 4)
                menu
            }
        }
    }

    @ViewBuilder
    private func manualAssignmentRow(
        _ item: CurriculumManualAssignment,
        categories: [CurriculumCreditProgressLine],
        target: CurriculumTarget
    ) -> some View {
        let info = VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Text("\(CurriculumCreditFormat.format(item.credits)) 学分 · 已计入\(item.categoryName)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        let menu = Menu {
            ForEach(categories) { line in
                Button {
                    assignManualCategory(
                        line.key,
                        categoryName: line.name,
                        courseKey: item.courseKey,
                        courseName: item.name,
                        targetSnapshot: target
                    )
                } label: {
                    if line.key == item.categoryKey {
                        Label(line.name, systemImage: "checkmark")
                    } else {
                        Text(line.name)
                    }
                }
            }
            Divider()
            Button("恢复未归类", role: .destructive) {
                assignManualCategory(
                    nil,
                    categoryName: nil,
                    courseKey: item.courseKey,
                    courseName: item.name,
                    targetSnapshot: target
                )
            }
        } label: {
            Label("更改", systemImage: "arrow.left.arrow.right")
        }
        .pocketSecondaryButton()
        .disabled(account.isChanging)
        .accessibilityLabel("更改\(item.name)归类")

        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                info
                menu
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 8) {
                info
                Spacer(minLength: 4)
                menu
            }
        }
    }

    private func assignManualCategory(
        _ categoryKey: String?,
        categoryName: String?,
        courseKey: String,
        courseName: String,
        targetSnapshot: CurriculumTarget
    ) {
        let previousCategory = targetStore.target?.manualCategories[courseKey]
        var saveFailed = false
        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
            do {
                try targetStore.setManualCategory(categoryKey, for: courseKey)
            } catch {
                saveFailed = true
            }
        }
        guard !saveFailed else {
            // storageIssue is updated by CurriculumTargetStore and displayed above.
            return
        }
        PocketHaptics.selection()
        let message: String = if let categoryName {
            "已将「\(courseName)」归入\(categoryName)"
        } else {
            "已将「\(courseName)」恢复为未归类"
        }
        toastCenter.showUndo(message, icon: "tag") {
            guard let current = targetStore.target,
                  current.cohort == targetSnapshot.cohort,
                  current.collegeId == targetSnapshot.collegeId,
                  current.majorId == targetSnapshot.majorId,
                  current.accountVersion == targetSnapshot.accountVersion else {
                return
            }
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                try? targetStore.setManualCategory(previousCategory, for: courseKey)
            }
        }
    }

    private func clearAllManualCategories() {
        var saveFailed = false
        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
            do {
                try targetStore.clearManualCategories()
            } catch {
                saveFailed = true
            }
        }
        guard !saveFailed else {
            // storageIssue is updated by CurriculumTargetStore and displayed above.
            return
        }
        PocketHaptics.selection()
        toastCenter.showStatus("已恢复全部手动归类", icon: "arrow.uturn.backward.circle.fill")
    }

    private func resolveProgress(
        entry: CurriculumCatalog.Entry,
        detail: CurriculumCatalog.Detail,
        target: CurriculumTarget,
        report: GradesReport
    ) -> (incomplete: Bool, progress: CurriculumCreditProgress) {
        let manualKey = target.manualCategories
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")
        let key = "\(target.cohort)|\(target.collegeId)|\(target.majorId)|\(target.directionCode ?? "")|\(detail.majorId)|\(names != nil)|\(electives != nil)|\(ObjectIdentifier(report).debugDescription)|\(gradesModel.hasRetainedTerms)|\(manualKey)"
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
            grades: extracted.courses,
            manualCategories: target.manualCategories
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
