import SwiftUI

private let courseEvalAuthNotice =
    "提交课程评价须使用学生邮箱（@s.upc.edu.cn）；教职工邮箱仅支持浏览与提交资料纠错。"

struct CourseEvalView: View {
    @Bindable var model: CourseEvalModel
    var initialQuery: String? = nil
    var initialCourseOnly: Bool = false

    @State private var showAuthSheet = false
    @State private var showAccountSheet = false
    @State private var composingOffering: EvalOffering?
    @State private var showComposer = false
    @State private var editingReview: OwnerEvalReview?
    @State private var reportingReviewId: String?
    @State private var showGovernanceSheet = false
    @State private var handledInitialLaunch = false

    var body: some View {
        PageScroll(maxWidth: 820) {
            if let teacher = model.activeTeacher {
                teacherDetailContent(teacher)
            } else {
                teacherListContent
            }
        }
        .navigationTitle(model.activeTeacher?.name ?? "课程评价")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.activeTeacher != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.closeTeacher()
                    } label: {
                        Label("列表", systemImage: "chevron.left")
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if model.communityAuth.user == nil {
                        showAuthSheet = true
                    } else {
                        showAccountSheet = true
                    }
                } label: {
                    Text(model.communityAuth.user?.nickname ?? "登录")
                        .font(.subheadline.weight(.medium))
                }
                Button {
                    Task {
                        if let tid = model.activeTeacherId {
                            await model.openTeacher(tid)
                        } else {
                            await model.activate(forceRefresh: true)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")
            }
        }
        .task {
            let cleanQuery = initialQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let shouldExternalSearch = !handledInitialLaunch && !cleanQuery.isEmpty
            handledInitialLaunch = true
            await model.activate(skipInitialSearch: shouldExternalSearch)
            if shouldExternalSearch {
                await model.applyExternalSearch(query: cleanQuery, courseOnly: initialCourseOnly)
            }
        }
        .sheet(isPresented: $showAuthSheet) {
            CommunityAuthSheet(
                auth: model.communityAuth,
                extraNotice: courseEvalAuthNotice
            ) { _ in
                Task { await model.onAuthChanged() }
            }
        }
        .sheet(isPresented: $showAccountSheet) {
            if let user = model.communityAuth.user {
                CourseEvalAccountSheet(
                    user: user,
                    model: model,
                    onEditReview: { rev in
                        editingReview = rev
                        composingOffering = nil
                        showComposer = true
                    },
                    onOpenTeacher: { tid in Task { await model.openTeacher(tid) } }
                )
            }
        }
        .sheet(isPresented: $showComposer) {
            if let user = model.communityAuth.user,
               let targetTeacherId = editingReview?.teacherId ?? model.activeTeacher?.id {
                let targetName = (editingReview?.teacherName.isEmpty == false ? editingReview?.teacherName : nil)
                    ?? model.activeTeacher?.name
                    ?? ""
                CourseEvalReviewComposerSheet(
                    teacherName: targetName,
                    teacherId: targetTeacherId,
                    offerings: model.activeTeacher?.offerings ?? [],
                    preselectedOffering: composingOffering,
                    editingReview: editingReview,
                    meta: model.meta,
                    currentUser: user,
                    model: model,
                    onRequestReLogin: { showAuthSheet = true },
                    onSubmitted: {
                        editingReview = nil
                        composingOffering = nil
                    }
                )
            }
        }
        .sheet(item: Binding(
            get: { reportingReviewId.map { EvalReviewIdItem(id: $0) } },
            set: { reportingReviewId = $0?.id }
        )) { item in
            CourseEvalReportSheet { reason, note in
                Task { _ = await model.reportReview(reviewId: item.id, reason: reason, note: note) }
            }
        }
        .sheet(isPresented: $showGovernanceSheet) {
            if let teacher = model.activeTeacher {
                CourseEvalGovernanceSheet(teacher: teacher, model: model)
            }
        }
    }

    private var teacherListContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.loadingMeta || model.loadingTeachers {
                ProgressView().frame(maxWidth: .infinity)
            }
            if model.meta.serviceMode == "READ_ONLY" || model.errorMessage != nil || model.usingCachedMeta {
                PocketCard {
                    HStack {
                        Text(listBannerText)
                            .font(.caption)
                            .foregroundStyle(model.errorMessage != nil ? .red : .secondary)
                        Spacer()
                        Button("重试") { Task { await model.activate(forceRefresh: true) } }
                            .font(.caption.weight(.semibold))
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(model.courseOnly ? "按课程名搜索教师…" : "搜索教师姓名或课程名", text: $model.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await model.searchTeachers(reset: true) } }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        Task { await model.searchTeachers(reset: true) }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())

            HStack(spacing: 6) {
                PocketChip(title: "全部", selected: !model.courseOnly, horizontalPadding: 12) {
                    Task { await model.setCourseOnly(false) }
                }
                PocketChip(title: "仅搜课程", selected: model.courseOnly, horizontalPadding: 12) {
                    Task { await model.setCourseOnly(true) }
                }
                PocketChip(title: "仅本学期", selected: model.onlyThisTerm, horizontalPadding: 12) {
                    Task { await model.toggleOnlyThisTerm() }
                }
                Spacer()
                Button("搜索") { Task { await model.searchTeachers(reset: true) } }
                    .font(.subheadline.weight(.medium))
            }

            if !model.meta.colleges.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        PocketChip(title: "全部学院", selected: model.selectedCollegeId.isEmpty, horizontalPadding: 12) {
                            Task { await model.selectCollege("") }
                        }
                        ForEach(model.meta.colleges) { college in
                            PocketChip(title: college.name, selected: model.selectedCollegeId == college.id, horizontalPadding: 12) {
                                Task { await model.selectCollege(college.id) }
                            }
                        }
                    }
                }
            }

            Text("共 \(model.totalTeachers) 位教师 · 按姓名稳定排序（不做总榜排名）")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if model.teachers.isEmpty && !model.loadingTeachers {
                StatePanel(
                    title: "未找到匹配的教师或课程记录",
                    detail: "试试切换学院、关闭筛选或更换关键词。",
                    icon: "magnifyingglass"
                )
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(model.teachers) { teacher in
                        TeacherListCard(teacher: teacher, minIndependentReviews: model.meta.minIndependentReviews) {
                            Task { await model.openTeacher(teacher.id) }
                        }
                    }
                }
                if model.hasMoreTeachers {
                    Button(model.loadingMoreTeachers ? "加载中…" : "加载更多（\(model.teachers.count)/\(model.totalTeachers)）") {
                        Task { await model.loadMoreTeachers() }
                    }
                    .pocketSecondaryButton()
                    .frame(maxWidth: .infinity)
                    .disabled(model.loadingMoreTeachers)
                }
            }
        }
    }

    private func teacherDetailContent(_ teacher: EvalTeacher) -> some View {
        let groups = groupOfferingsByCourse(teacher.offerings)
        return VStack(alignment: .leading, spacing: 12) {
            if model.loadingTeacherDetail {
                ProgressView().frame(maxWidth: .infinity)
            }

            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            EvalSmallBadge(evalIdentityKindLabel(teacher.identityKind))
                            if let campus = teacher.campus, !campus.isEmpty { EvalSmallBadge(campus) }
                            if teacher.hasCurrentTerm { EvalSmallBadge("本学期授课") }
                        }
                        Spacer()
                        Text(teacherScoreLabel(teacher))
                            .font(.subheadline.bold())
                            .foregroundStyle(teacher.ratingPublic ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    if teacher.identityKind == "timetable_unit_name" {
                        Text("该条目来自公开课表归档名称，尚未匹配到官方教师主页。如发现重名或学院有误，欢迎提交资料纠错。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Button("写评价") {
                            if model.communityAuth.user == nil {
                                showAuthSheet = true
                            } else {
                                editingReview = nil
                                composingOffering = teacher.offerings.first { $0.id == model.selectedOfferingFilterId }
                                    ?? teacher.offerings.first
                                showComposer = true
                            }
                        }
                        .pocketPrimaryButton()
                        .disabled(teacher.offerings.isEmpty || model.meta.serviceMode == "READ_ONLY")

                        Button("资料纠错") {
                            if model.communityAuth.user == nil {
                                showAuthSheet = true
                            } else {
                                showGovernanceSheet = true
                            }
                        }
                        .pocketSecondaryButton()
                        .disabled(model.meta.serviceMode == "READ_ONLY")
                    }
                }
            }

            PocketCard {
                CourseEvalRadarChart(
                    dimensions: teacher.dimensions,
                    ratingPublic: teacher.ratingPublic,
                    independentReviewerCount: teacher.independentReviewerCount,
                    minIndependentReviews: model.meta.minIndependentReviews
                )
            }

            Text("授课记录（点选筛选评价）").font(.headline)
            ForEach(groups) { group in
                CourseGroupCard(
                    group: group,
                    groupSelected: model.selectedCourseGroupKey == group.groupKey,
                    selectedOfferingId: model.selectedOfferingFilterId,
                    minIndependentReviews: model.meta.minIndependentReviews,
                    readOnly: model.meta.serviceMode == "READ_ONLY",
                    onSelectGroup: { Task { await model.selectCourseGroup(group) } },
                    onSelectOffering: { offId in Task { await model.selectOfferingFilter(offId) } },
                    onReviewCourse: {
                        if model.communityAuth.user == nil {
                            showAuthSheet = true
                        } else {
                            editingReview = nil
                            composingOffering = group.offerings.first { $0.id == model.selectedOfferingFilterId }
                                ?? group.latestOffering
                            showComposer = true
                        }
                    }
                )
            }

            HStack {
                Text("匿名反馈（\(model.totalReviews)）").font(.headline)
                Spacer()
                if model.selectedOfferingFilterId != nil || model.selectedCourseGroupKey != nil {
                    Button("查看全部") {
                        Task { await model.selectCourseGroup(nil) }
                    }
                    .font(.caption)
                }
            }

            if model.loadingReviews && model.reviews.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if model.reviews.isEmpty {
                Text("暂无已公开的评价记录，欢迎成为首位评价同学。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.reviews) { rev in
                    PublicEvalReviewCard(
                        review: rev,
                        onLike: {
                            if model.communityAuth.user == nil {
                                showAuthSheet = true
                            } else {
                                Task { _ = await model.toggleLike(reviewId: rev.id, currentlyLiked: rev.likedByMe) }
                            }
                        },
                        onReport: {
                            if model.communityAuth.user == nil {
                                showAuthSheet = true
                            } else {
                                reportingReviewId = rev.id
                            }
                        }
                    )
                }
                if model.hasMoreReviews {
                    Button(model.loadingReviews ? "加载中…" : "加载更多评价") {
                        Task { await model.loadMoreReviews() }
                    }
                    .pocketSecondaryButton()
                    .frame(maxWidth: .infinity)
                    .disabled(model.loadingReviews)
                }
            }
        }
    }

    private var listBannerText: String {
        if model.meta.serviceMode == "READ_ONLY" {
            return "课程评价当前处于只读维护状态，暂不支持提交或修改。"
        }
        if let err = model.errorMessage, model.usingCachedMeta {
            return "网络不可用，当前显示离线缓存：\(err)"
        }
        return model.errorMessage ?? "正在使用离线目录缓存"
    }

    private func teacherScoreLabel(_ teacher: EvalTeacher) -> String {
        if teacher.ratingPublic, let score = teacher.overallScore {
            return "\(formatEvalScore(score)) · \(teacher.reviewCount)人"
        }
        return "样本不足 \(teacher.independentReviewerCount)/\(model.meta.minIndependentReviews)"
    }
}

private struct EvalReviewIdItem: Identifiable {
    let id: String
}

private struct TeacherListCard: View {
    let teacher: EvalTeacher
    let minIndependentReviews: Int
    let action: () -> Void

    var body: some View {
        let courses = Array(Set(teacher.offerings.map(\.courseName))).sorted().prefix(3).joined(separator: "、")
        let affiliation = [teacher.collegeName, teacher.title ?? "", teacher.campus ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        Button(action: action) {
            PocketCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        HStack(spacing: 6) {
                            Text(teacher.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                            EvalSmallBadge(evalIdentityKindLabel(teacher.identityKind))
                        }
                        Spacer(minLength: 8)
                        Text(scoreText)
                            .font(.caption.weight(teacher.ratingPublic ? .bold : .regular))
                            .foregroundStyle(teacher.ratingPublic ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    if !affiliation.isEmpty {
                        Text(affiliation).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !courses.isEmpty {
                        Text("课程：\(courses)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if teacher.hasCurrentTerm {
                        EvalSmallBadge("本学期开课")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    private var scoreText: String {
        if teacher.ratingPublic, let score = teacher.overallScore {
            return "\(formatEvalScore(score)) · \(teacher.reviewCount)人"
        }
        if teacher.independentReviewerCount > 0 {
            return "样本不足 \(teacher.independentReviewerCount)/\(minIndependentReviews)"
        }
        return "暂无评分"
    }
}

private struct CourseGroupCard: View {
    let group: GroupedCourseOfferings
    let groupSelected: Bool
    let selectedOfferingId: String?
    let minIndependentReviews: Int
    let readOnly: Bool
    let onSelectGroup: () -> Void
    let onSelectOffering: (String) -> Void
    let onReviewCourse: () -> Void

    var body: some View {
        let latest = group.latestOffering
        let assessment = formatAssessmentSummary(group.aggregatedAssessmentCounts)
        let codeLabel: String? = switch group.distinctCodes.count {
        case 0: nil
        case 1: group.distinctCodes[0]
        default: "\(group.distinctCodes[0]) 等\(group.distinctCodes.count)个编号"
        }
        let termLabel = group.offerings.count > 1
            ? "\(latest.yearTerm) · 共\(group.offerings.count)学期"
            : latest.yearTerm
        let scorePart = (latest.ratingPublic && latest.overallScore != nil)
            ? "\(formatEvalScore(latest.overallScore!)) · \(group.totalReviews)人"
            : "样本不足 \(group.maxIndependentReviewers)/\(minIndependentReviews)"
        let metaLine = [termLabel, codeLabel, scorePart].compactMap { $0 }.joined(separator: " · ")

        PocketCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.courseName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(groupSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Text(metaLine).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelectGroup)

                    Button("评此课", action: onReviewCourse)
                        .font(.caption.weight(.medium))
                        .disabled(readOnly)
                }
                if !assessment.isEmpty {
                    EvalSmallBadge("考核：\(assessment)")
                }
                if group.offerings.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            PocketChip(title: "全部学期", selected: groupSelected && selectedOfferingId == nil, horizontalPadding: 10) {
                                onSelectGroup()
                            }
                            ForEach(group.offerings) { off in
                                let label = (group.distinctCodes.count > 1 && !(off.courseCode ?? "").isEmpty)
                                    ? "\(off.yearTerm) (\(off.courseCode!))"
                                    : off.yearTerm
                                PocketChip(title: label, selected: selectedOfferingId == off.id, horizontalPadding: 10) {
                                    onSelectOffering(off.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct PublicEvalReviewCard: View {
    let review: PublicEvalReview
    let onLike: () -> Void
    let onReport: () -> Void

    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(review.authorNickname).font(.caption.weight(.semibold))
                    Spacer()
                    Text([
                        review.createdWeek.isEmpty ? nil : "\(review.createdWeek) 当周",
                        review.yearTerm.isEmpty ? nil : review.yearTerm,
                    ].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if !review.courseName.isEmpty {
                    Text(review.courseName).font(.caption).foregroundStyle(.tint)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], alignment: .leading, spacing: 4) {
                    if let mode = review.assessmentMode {
                        EvalSmallBadge(mode.label)
                    }
                    let vals = review.dimensions.asList
                    ForEach(0..<courseEvalDimensionSpecs.count, id: \.self) { idx in
                        if let score = vals[idx] {
                            EvalSmallBadge("\(courseEvalDimensionSpecs[idx].shortLabel) \(formatEvalScore(score))")
                        }
                    }
                }
                if let comment = review.comment, !comment.isEmpty {
                    Text(comment).font(.subheadline)
                }
                HStack {
                    Button(action: onLike) {
                        HStack(spacing: 4) {
                            Image(systemName: review.likedByMe ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .font(.caption)
                            Text("\(review.likeCount)").font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(review.likedByMe ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Spacer()
                    Button("举报", action: onReport).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct EvalSmallBadge: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))
    }
}
