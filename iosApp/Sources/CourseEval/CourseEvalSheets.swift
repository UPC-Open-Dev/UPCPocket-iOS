import SwiftUI

struct CourseEvalReviewComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let teacherName: String
    let teacherId: String
    let offerings: [EvalOffering]
    let preselectedOffering: EvalOffering?
    let editingReview: OwnerEvalReview?
    let meta: CourseEvalMeta
    let currentUser: CommunityUser
    let model: CourseEvalModel
    let onRequestReLogin: () -> Void
    let onSubmitted: () -> Void

    @State private var selectedOffering: EvalOffering?
    @State private var ticks = SixDimensionsTicks()
    @State private var assessmentMode: EvalAssessmentMode?
    @State private var hasFinalExam = false
    @State private var comment = ""
    @State private var busy = false
    @State private var errorMsg: String?

    private var accountBlocked: Bool { currentUser.accountKind != .student }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if accountBlocked {
                        accountBlockedCard
                    }
                    if editingReview == nil {
                        Text("选择课程与学期").font(.subheadline.weight(.semibold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(offerings) { off in
                                    PocketChip(
                                        title: "\(off.courseName) · \(off.yearTerm)",
                                        selected: selectedOffering?.id == off.id,
                                        horizontalPadding: 12
                                    ) {
                                        selectedOffering = off
                                        errorMsg = nil
                                    }
                                }
                            }
                        }
                    } else if let editingReview {
                        Text("课程：\(editingReview.courseName) · \(editingReview.yearTerm)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Text("六维评分（4.0–5.0，步长 0.1；审核通过后匿名按周展示）")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    dimensionSlider(courseEvalDimensionSpecs[0], tick: $ticks.attendance)
                    dimensionSlider(courseEvalDimensionSpecs[1], tick: $ticks.grading)
                    dimensionSlider(courseEvalDimensionSpecs[2], tick: $ticks.effort)
                    dimensionSlider(courseEvalDimensionSpecs[3], tick: $ticks.workload)
                    dimensionSlider(courseEvalDimensionSpecs[4], tick: $ticks.approachability)
                    dimensionSlider(courseEvalDimensionSpecs[5], tick: $ticks.teaching)

                    assessmentSection

                    if meta.commentsEnabled {
                        let maxLen = min(max(meta.commentMaxLength, 50), 2000)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("文字评论（可选，\(comment.unicodeScalars.count)/\(maxLen)）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $comment)
                                .frame(minHeight: 88)
                                .padding(8)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                                .onChange(of: comment) { _, next in
                                    if next.unicodeScalars.count > maxLen {
                                        comment = String(next.unicodeScalars.prefix(maxLen))
                                    }
                                    errorMsg = nil
                                }
                        }
                    } else {
                        Text("文字评论当前未开放，本次提交仅保存六维评分。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let errorMsg {
                        Text(errorMsg).font(.footnote).foregroundStyle(.red)
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(submitLabel)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(busy || accountBlocked || (editingReview == nil && selectedOffering == nil))
                }
                .padding(20)
            }
            .navigationTitle(editingReview == nil ? "评价 · \(teacherName)" : "修改重提 · \(teacherName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(busy)
                }
            }
            .onAppear {
                selectedOffering = preselectedOffering
                    ?? offerings.first { $0.courseId == editingReview?.courseId && $0.termId == editingReview?.termId }
                    ?? offerings.first
                if let editingReview {
                    ticks = editingReview.dimensions.toTicks()
                    assessmentMode = editingReview.assessmentMode
                    hasFinalExam = editingReview.assessmentMode == .finalClosed ||
                        editingReview.assessmentMode == .finalOpen ||
                        editingReview.assessmentMode == .finalSemiOpen
                    comment = editingReview.comment ?? ""
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private var accountBlockedCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(currentUser.accountKind == .staff
                     ? "当前为教职工邮箱账号（@upc.edu.cn）。课程评分仅向学生邮箱（@s.upc.edu.cn）开放，你仍可浏览公开评价或提交资料纠错。"
                     : "当前账号身份待核验。请先退出并重新登录一次校园邮箱账号以完成身份确认。")
                    .font(.caption)
                    .foregroundStyle(.red)
                if currentUser.accountKind == .unknown {
                    Button("退出并重新登录") {
                        Task {
                            await model.communityAuth.logout()
                            await model.onAuthChanged()
                            dismiss()
                            onRequestReLogin()
                        }
                    }
                    .pocketSecondaryButton()
                }
            }
        }
    }

    private var assessmentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("考核方式（可选）").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                PocketChip(title: "过程化考核", selected: assessmentMode == .processOnly, horizontalPadding: 12) {
                    if assessmentMode == .processOnly {
                        assessmentMode = nil
                    } else {
                        assessmentMode = .processOnly
                        hasFinalExam = false
                    }
                }
                PocketChip(title: "有期末考试", selected: hasFinalExam, horizontalPadding: 12) {
                    if hasFinalExam {
                        hasFinalExam = false
                        assessmentMode = nil
                    } else {
                        hasFinalExam = true
                        assessmentMode = .finalClosed
                    }
                }
            }
            if hasFinalExam {
                HStack(spacing: 8) {
                    ForEach([
                        (EvalAssessmentMode.finalClosed, "闭卷"),
                        (.finalOpen, "开卷"),
                        (.finalSemiOpen, "半开卷"),
                    ], id: \.0.id) { mode, label in
                        PocketChip(title: label, selected: assessmentMode == mode, horizontalPadding: 12) {
                            assessmentMode = mode
                        }
                    }
                }
            }
        }
    }

    private func dimensionSlider(_ spec: EvalDimensionSpec, tick: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(spec.title).font(.subheadline.weight(.medium))
                    Text("\(spec.lowHint) ↔ \(spec.highHint)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        tick.wrappedValue = max(40, tick.wrappedValue - 1)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .disabled(tick.wrappedValue <= 40)
                    .accessibilityLabel("减少 \(spec.title)")

                    Text(formatTickScore(tick.wrappedValue))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.tint)
                        .frame(minWidth: 32)

                    Button {
                        tick.wrappedValue = min(50, tick.wrappedValue + 1)
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .disabled(tick.wrappedValue >= 50)
                    .accessibilityLabel("增加 \(spec.title)")
                }
            }
            Slider(
                value: Binding(
                    get: { Double(tick.wrappedValue) },
                    set: { tick.wrappedValue = min(50, max(40, Int($0.rounded()))) }
                ),
                in: 40...50,
                step: 1
            )
        }
    }

    private var submitLabel: String {
        let willAutoApprove = meta.autoApproveScoreOnly &&
            (!meta.commentsEnabled || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if editingReview == nil {
            return willAutoApprove ? "提交评分" : "提交审核"
        }
        return willAutoApprove ? "保存修改" : "重新提交审核"
    }

    private func submit() {
        let courseId = editingReview?.courseId ?? selectedOffering?.courseId ?? ""
        let termId = editingReview?.termId ?? selectedOffering?.termId ?? ""
        guard !courseId.isEmpty, !termId.isEmpty else {
            errorMsg = "请先选择对应课程与学期"
            return
        }
        busy = true
        errorMsg = nil
        Task {
            defer { busy = false }
            switch await model.submitReview(
                teacherId: teacherId,
                courseId: courseId,
                termId: termId,
                editingReviewId: editingReview?.id,
                ticks: ticks,
                assessmentMode: assessmentMode,
                comment: meta.commentsEnabled ? comment : nil
            ) {
            case .success:
                onSubmitted()
                dismiss()
            case .failure(let error):
                errorMsg = error.message
            }
        }
    }
}

struct CourseEvalReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSubmit: (EvalReportReason, String) -> Void

    @State private var reason: EvalReportReason = .falseInfo
    @State private var note = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Picker("举报原因", selection: $reason) {
                    ForEach(EvalReportReason.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.wheel)
                .frame(maxHeight: 140)
                TextField("补充说明（可选，最多 300 字）", text: $note)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: note) { _, next in
                        if next.unicodeScalars.count > 300 {
                            note = String(next.unicodeScalars.prefix(300))
                        }
                    }
                Spacer()
            }
            .padding(20)
            .navigationTitle("举报评价")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交举报") {
                        onSubmit(reason, note)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct CourseEvalGovernanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let teacher: EvalTeacher
    let model: CourseEvalModel

    @State private var type: GovernanceRequestType = .teacherProfileCorrection
    @State private var statement = ""
    @State private var evidence = ""
    @State private var busy = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        ForEach([GovernanceRequestType.teacherProfileCorrection, .courseOfferingCorrection]) { item in
                            PocketChip(title: item.label, selected: type == item, horizontalPadding: 12) {
                                type = item
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("需更正内容说明（5–1000 字）").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $statement)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            .onChange(of: statement) { _, next in
                                if next.unicodeScalars.count > 1000 {
                                    statement = String(next.unicodeScalars.prefix(1000))
                                }
                                errorMsg = nil
                            }
                    }
                    TextField("官方依据或来源链接（可选）", text: $evidence)
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    if let errorMsg {
                        Text(errorMsg).font(.footnote).foregroundStyle(.red)
                    }
                    Button {
                        busy = true
                        errorMsg = nil
                        Task {
                            defer { busy = false }
                            switch await model.submitGovernanceRequest(
                                requestType: type,
                                targetTeacherId: teacher.id,
                                statement: statement,
                                evidenceSummary: evidence
                            ) {
                            case .success:
                                dismiss()
                            case .failure(let error):
                                errorMsg = error.message
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text("提交工单")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(busy)
                }
                .padding(20)
            }
            .navigationTitle("资料纠错 · \(teacher.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }
}

struct CourseEvalAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let user: CommunityUser
    let model: CourseEvalModel
    let onEditReview: (OwnerEvalReview) -> Void
    let onOpenTeacher: (String) -> Void

    @State private var tab = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CommunityAccountProfileSection(
                        user: user,
                        auth: model.communityAuth,
                        onSignedOut: {
                            Task { await model.onAuthChanged() }
                            dismiss()
                        },
                        onAccountDeleted: {
                            Task { await model.onAuthChanged() }
                            dismiss()
                        }
                    )
                    Divider()
                    Picker("记录", selection: $tab) {
                        Text("我的评价 (\(model.myReviews.count))").tag(0)
                        Text("纠错工单 (\(model.myGovernance.count))").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if tab == 0 {
                        myReviewsSection
                    } else {
                        myGovernanceSection
                    }
                }
                .padding(20)
            }
            .navigationTitle("我的课程评价")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await model.loadMyReviews()
                await model.loadMyGovernanceRequests()
            }
        }
    }

    @ViewBuilder
    private var myReviewsSection: some View {
        if model.loadingMyReviews {
            ProgressView().frame(maxWidth: .infinity)
        } else if model.myReviews.isEmpty {
            Text("还没有提交过课程评价。").font(.subheadline).foregroundStyle(.secondary)
        } else {
            ForEach(model.myReviews) { rev in
                PocketCard {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(rev.teacherName) · \(rev.courseName)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(evalReviewStatusLabel(rev.status))
                                .font(.caption2)
                                .foregroundStyle(.tint)
                        }
                        Text(rev.yearTerm).font(.caption2).foregroundStyle(.secondary)
                        if let mode = rev.assessmentMode {
                            Text("考核方式：\(mode.label)").font(.caption2).foregroundStyle(.secondary)
                        }
                        if !rev.rejectReason.isEmpty {
                            Text("驳回原因：\(rev.rejectReason)").font(.caption).foregroundStyle(.red)
                        }
                        if let text = rev.comment, !text.isEmpty {
                            Text(text).font(.caption).lineLimit(3)
                        }
                        if rev.status == "PENDING_REVIEW" || rev.status == "REJECTED" || rev.status == "APPROVED" {
                            HStack(spacing: 12) {
                                Button(rev.status == "APPROVED" ? "修改" : "修改重提") {
                                    dismiss()
                                    onEditReview(rev)
                                }
                                .font(.caption)
                                Button("撤回", role: .destructive) {
                                    Task { _ = await model.withdrawReview(rev.id) }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                .onTapGesture {
                    dismiss()
                    onOpenTeacher(rev.teacherId)
                }
            }
        }
    }

    @ViewBuilder
    private var myGovernanceSection: some View {
        if model.loadingMyGovernance {
            ProgressView().frame(maxWidth: .infinity)
        } else if model.myGovernance.isEmpty {
            Text("还没有提交过资料纠错工单。").font(.subheadline).foregroundStyle(.secondary)
        } else {
            ForEach(model.myGovernance) { req in
                PocketCard {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(req.requestType.label).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(evalGovernanceStatusLabel(req.status))
                                .font(.caption2)
                                .foregroundStyle(.tint)
                        }
                        Text(req.statement).font(.caption).lineLimit(3)
                        if !req.resolution.isEmpty {
                            Text("处理结果：\(req.resolution)").font(.caption2).foregroundStyle(.secondary)
                        }
                        if req.status == "submitted" || req.status == "triaged" {
                            Button("撤回工单", role: .destructive) {
                                Task { _ = await model.withdrawGovernanceRequest(req.id) }
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }
}
