import Foundation
import Observation

private let courseEvalTeacherPageSize = 20
private let courseEvalReviewPageSize = 20

/// Stateful course evaluation controller. Zero network I/O on init; callers invoke `activate()` on appearance.
@MainActor @Observable
final class CourseEvalModel {
    private let api: CourseEvalApiClient
    let communityAuth: CommunityAuthModel
    private let cacheStore: CourseEvalCacheStore

    private(set) var meta = CourseEvalMeta()
    private(set) var usingCachedMeta = false
    private(set) var loadingMeta = false
    var query = ""
    private(set) var selectedCollegeId = ""
    private(set) var onlyThisTerm = false
    private(set) var courseOnly = false
    private(set) var teachers: [EvalTeacher] = []
    private(set) var totalTeachers = 0
    private(set) var page = 0
    private(set) var loadingTeachers = false
    private(set) var loadingMoreTeachers = false

    private(set) var activeTeacherId: String?
    private(set) var activeTeacher: EvalTeacher?
    private(set) var loadingTeacherDetail = false
    private(set) var selectedCourseGroupKey: String?
    private(set) var selectedOfferingFilterId: String?
    private(set) var reviews: [PublicEvalReview] = []
    private(set) var totalReviews = 0
    private(set) var reviewsPage = 0
    private(set) var loadingReviews = false

    private(set) var myReviews: [OwnerEvalReview] = []
    private(set) var loadingMyReviews = false
    private(set) var myGovernance: [GovernanceRequestRecord] = []
    private(set) var loadingMyGovernance = false

    private(set) var infoMessage: String?
    private(set) var errorMessage: String?

    @ObservationIgnored private var localHydrated = false
    @ObservationIgnored private var activating = false
    @ObservationIgnored private var lastEtag = ""
    @ObservationIgnored private var searchGeneration: UInt64 = 0

    var hasMoreTeachers: Bool { teachers.count < totalTeachers }
    var hasMoreReviews: Bool { reviews.count < totalReviews }
    private var currentToken: String? { communityAuth.currentToken }

    init(
        api: CourseEvalApiClient? = nil,
        communityAuth: CommunityAuthModel,
        cacheStore: CourseEvalCacheStore = CourseEvalCacheStore()
    ) {
        self.api = api ?? (try! CourseEvalApiClient(baseUrl: courseEvalDefaultBaseURL))
        self.communityAuth = communityAuth
        self.cacheStore = cacheStore
    }

    func activate(forceRefresh: Bool = false, skipInitialSearch: Bool = false) async {
        guard !activating else { return }
        activating = true
        defer { activating = false }

        if !localHydrated {
            localHydrated = true
            if let cached = cacheStore.load() {
                lastEtag = cached.etag
                meta = cached.meta
                usingCachedMeta = true
                if teachers.isEmpty {
                    teachers = cached.defaultTeachers
                    totalTeachers = cached.defaultTotalTeachers
                }
            }
        }
        await communityAuth.hydrate(forceRefreshMeta: forceRefresh)
        await refreshMetaInternal()
        if !skipInitialSearch && (forceRefresh || teachers.isEmpty || usingCachedMeta) {
            await searchTeachers(reset: true)
        }
    }

    private func refreshMetaInternal() async {
        loadingMeta = true
        let etagToSend = (meta.catalogVersion > 0 && !lastEtag.isEmpty) ? lastEtag : nil
        switch await api.fetchMeta(ifNoneMatch: etagToSend) {
        case .updated(let fetched, let etag):
            lastEtag = etag
            meta = fetched
            usingCachedMeta = false
            loadingMeta = false
            errorMessage = nil
            cacheStore.save(CourseEvalMetaCacheEntry(
                etag: etag,
                meta: fetched,
                cachedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                defaultTeachers: Array(teachers.prefix(courseEvalTeacherPageSize)),
                defaultTotalTeachers: totalTeachers
            ))
        case .notModified:
            usingCachedMeta = false
            loadingMeta = false
        case .failure(let error):
            loadingMeta = false
            usingCachedMeta = meta.catalogVersion > 0
            errorMessage = error.message
        }
    }

    func selectCollege(_ collegeId: String) async {
        selectedCollegeId = collegeId
        await searchTeachers(reset: true)
    }

    func toggleOnlyThisTerm() async {
        onlyThisTerm.toggle()
        await searchTeachers(reset: true)
    }

    func setCourseOnly(_ enabled: Bool) async {
        guard courseOnly != enabled else { return }
        courseOnly = enabled
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await searchTeachers(reset: true)
        }
    }

    func applyExternalSearch(query externalQuery: String, courseOnly externalCourseOnly: Bool) async {
        activeTeacherId = nil
        activeTeacher = nil
        selectedCourseGroupKey = nil
        selectedOfferingFilterId = nil
        reviews = []
        totalReviews = 0
        query = externalQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        courseOnly = externalCourseOnly
        selectedCollegeId = ""
        onlyThisTerm = false
        await searchTeachers(reset: true)
    }

    func searchTeachers(reset: Bool = true) async {
        let gen: UInt64
        if reset {
            searchGeneration &+= 1
            gen = searchGeneration
        } else {
            gen = searchGeneration
        }
        let nextPage = reset ? 0 : page + 1
        let snapQuery = query
        let snapCollege = selectedCollegeId
        let snapThisTerm = onlyThisTerm
        let snapCourseOnly = courseOnly

        loadingTeachers = reset
        loadingMoreTeachers = !reset
        if reset { errorMessage = nil }

        let result = await api.listTeachers(
            query: snapQuery,
            collegeId: snapCollege,
            onlyThisTerm: snapThisTerm,
            courseOnly: snapCourseOnly,
            page: nextPage,
            pageSize: courseEvalTeacherPageSize
        )
        guard gen == searchGeneration else { return }

        switch result {
        case .success(let response):
            let isDefaultFirstPage = reset &&
                snapQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                snapCollege.isEmpty &&
                !snapThisTerm &&
                !snapCourseOnly
            if reset {
                teachers = response.items
            } else {
                let existingIds = Set(teachers.map(\.id))
                teachers.append(contentsOf: response.items.filter { !existingIds.contains($0.id) })
            }
            totalTeachers = response.total
            page = nextPage
            loadingTeachers = false
            loadingMoreTeachers = false
            errorMessage = nil

            if isDefaultFirstPage && meta.catalogVersion > 0 {
                cacheStore.save(CourseEvalMetaCacheEntry(
                    etag: lastEtag,
                    meta: meta,
                    cachedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                    defaultTeachers: Array(response.items.prefix(courseEvalTeacherPageSize)),
                    defaultTotalTeachers: response.total
                ))
            }
        case .failure(let error):
            loadingTeachers = false
            loadingMoreTeachers = false
            errorMessage = error.message
        }
    }

    func loadMoreTeachers() async {
        guard !loadingTeachers, !loadingMoreTeachers, hasMoreTeachers else { return }
        await searchTeachers(reset: false)
    }

    func openTeacher(_ teacherId: String) async {
        let existing = teachers.first { $0.id == teacherId }
        activeTeacherId = teacherId
        activeTeacher = existing
        loadingTeacherDetail = true
        selectedCourseGroupKey = nil
        selectedOfferingFilterId = nil
        reviews = []
        totalReviews = 0
        reviewsPage = 0

        switch await api.getTeacher(teacherId: teacherId) {
        case .success(let teacher):
            activeTeacher = teacher
            loadingTeacherDetail = false
        case .failure(let error):
            loadingTeacherDetail = false
            infoMessage = error.message
        }
        await loadReviewsInternal(teacherId: teacherId, courseId: "", courseName: "", termId: "", reset: true)
    }

    func closeTeacher() {
        activeTeacherId = nil
        activeTeacher = nil
        selectedCourseGroupKey = nil
        selectedOfferingFilterId = nil
        reviews = []
        totalReviews = 0
        reviewsPage = 0
    }

    func selectCourseGroup(_ group: GroupedCourseOfferings?) async {
        guard let teacher = activeTeacher else { return }
        let clearing = group == nil || (selectedCourseGroupKey == group?.groupKey && selectedOfferingFilterId == nil)
        selectedCourseGroupKey = clearing ? nil : group?.groupKey
        selectedOfferingFilterId = nil
        await loadReviewsInternal(
            teacherId: teacher.id,
            courseId: "",
            courseName: clearing ? "" : (group?.courseName ?? ""),
            termId: "",
            reset: true
        )
    }

    func selectOfferingFilter(_ offeringId: String?) async {
        guard let teacher = activeTeacher else { return }
        let nextId = (selectedOfferingFilterId == offeringId) ? nil : offeringId
        let off = teacher.offerings.first { $0.id == nextId }
        selectedOfferingFilterId = nextId
        if let off {
            let norm = normalizeCourseName(off.courseName)
            selectedCourseGroupKey = norm.isEmpty ? off.courseId : norm
        } else {
            selectedCourseGroupKey = nil
        }
        await loadReviewsInternal(
            teacherId: teacher.id,
            courseId: off?.courseId ?? "",
            courseName: "",
            termId: off?.termId ?? "",
            reset: true
        )
    }

    func loadMoreReviews() async {
        guard let teacher = activeTeacher, !loadingReviews, hasMoreReviews else { return }
        let off = teacher.offerings.first { $0.id == selectedOfferingFilterId }
        let groupCourseName: String
        if off == nil, let key = selectedCourseGroupKey {
            groupCourseName = groupOfferingsByCourse(teacher.offerings).first { $0.groupKey == key }?.courseName ?? ""
        } else {
            groupCourseName = ""
        }
        await loadReviewsInternal(
            teacherId: teacher.id,
            courseId: off?.courseId ?? "",
            courseName: groupCourseName,
            termId: off?.termId ?? "",
            reset: false
        )
    }

    private func loadReviewsInternal(
        teacherId: String,
        courseId: String,
        courseName: String,
        termId: String,
        reset: Bool
    ) async {
        let nextPage = reset ? 0 : reviewsPage + 1
        loadingReviews = true
        defer { loadingReviews = false }
        switch await api.listTeacherReviews(
            teacherId: teacherId,
            courseId: courseId,
            courseName: courseName,
            termId: termId,
            page: nextPage,
            pageSize: courseEvalReviewPageSize,
            bearerToken: currentToken
        ) {
        case .success(let response):
            if reset {
                reviews = response.items
            } else {
                let existingIds = Set(reviews.map(\.id))
                reviews.append(contentsOf: response.items.filter { !existingIds.contains($0.id) })
            }
            totalReviews = response.total
            reviewsPage = nextPage
        case .failure(let error):
            infoMessage = error.message
        }
    }

    func submitReview(
        teacherId: String,
        courseId: String,
        termId: String,
        editingReviewId: String?,
        ticks: SixDimensionsTicks,
        assessmentMode: EvalAssessmentMode? = nil,
        comment: String? = nil
    ) async -> CourseEvalResult<ReviewWriteResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        guard ticks.isValid else {
            return .failure(CourseEvalError(code: "VALIDATION_FAILED", message: "评分须在 4.0 到 5.0 之间且最多一位小数"))
        }
        let cleanComment: String?
        if meta.commentsEnabled {
            let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            cleanComment = trimmed.isEmpty ? nil : trimmed
        } else {
            cleanComment = nil
        }
        let dims = ticks.toSixDimensions()
        let result = await executeWithPoW { powToken, powSolution in
            if let editingReviewId {
                return await self.api.updateReview(
                    bearerToken: token,
                    reviewId: editingReviewId,
                    dimensions: dims,
                    assessmentMode: assessmentMode,
                    comment: cleanComment,
                    powToken: powToken,
                    powSolution: powSolution
                )
            } else {
                return await self.api.createReview(
                    bearerToken: token,
                    teacherId: teacherId,
                    courseId: courseId,
                    termId: termId,
                    dimensions: dims,
                    assessmentMode: assessmentMode,
                    comment: cleanComment,
                    powToken: powToken,
                    powSolution: powSolution
                )
            }
        }
        switch result {
        case .success(let response):
            let fallback = response.review.status == "APPROVED" ? "评价已生效并计入统计。" : "已提交，等待审核。"
            infoMessage = response.message.isEmpty ? fallback : response.message
            await loadMyReviews()
            if activeTeacherId == teacherId && (response.review.status == "APPROVED" || editingReviewId != nil) {
                if case .success(let refreshed) = await api.getTeacher(teacherId: teacherId) {
                    activeTeacher = refreshed
                }
                let off = activeTeacher?.offerings.first { $0.id == selectedOfferingFilterId }
                let groupName: String
                if off == nil, let key = selectedCourseGroupKey {
                    groupName = groupOfferingsByCourse(activeTeacher?.offerings ?? []).first { $0.groupKey == key }?.courseName ?? ""
                } else {
                    groupName = ""
                }
                await loadReviewsInternal(
                    teacherId: teacherId,
                    courseId: off?.courseId ?? "",
                    courseName: groupName,
                    termId: off?.termId ?? "",
                    reset: true
                )
            }
            return .success(response)
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func withdrawReview(_ reviewId: String) async -> CourseEvalResult<Void> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.withdrawReview(bearerToken: token, reviewId: reviewId) {
        case .success:
            myReviews = myReviews.map { $0.id == reviewId ? $0.withStatus("WITHDRAWN") : $0 }
            infoMessage = "评价已撤回"
            if let tid = activeTeacherId {
                await openTeacher(tid)
            }
            return .success(())
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func toggleLike(reviewId: String, currentlyLiked: Bool) async -> CourseEvalResult<ReviewLikeResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.setReviewLike(bearerToken: token, reviewId: reviewId, like: !currentlyLiked) {
        case .success(let response):
            reviews = reviews.map { rev in
                rev.id == reviewId ? rev.withLike(liked: response.liked, likeCount: response.likeCount) : rev
            }
            return .success(response)
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func reportReview(
        reviewId: String,
        reason: EvalReportReason,
        note: String
    ) async -> CourseEvalResult<ReviewReportResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        let result = await executeWithPoW { powToken, powSolution in
            await self.api.reportReview(
                bearerToken: token,
                reviewId: reviewId,
                reason: reason,
                note: note,
                powToken: powToken,
                powSolution: powSolution
            )
        }
        switch result {
        case .success(let response):
            if response.folded {
                reviews.removeAll { $0.id == reviewId }
                infoMessage = "感谢反馈，该评价已折叠待复核"
                if let tid = activeTeacherId, case .success(let teacher) = await api.getTeacher(teacherId: tid) {
                    activeTeacher = teacher
                }
            } else {
                infoMessage = "举报已受理，感谢反馈"
            }
            return .success(response)
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func submitGovernanceRequest(
        requestType: GovernanceRequestType,
        targetTeacherId: String?,
        targetCourseId: String? = nil,
        targetOfferingId: String? = nil,
        targetReviewId: String? = nil,
        statement: String,
        evidenceSummary: String = ""
    ) async -> CourseEvalResult<GovernanceRequestRecord> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (5...1000).contains(trimmed.unicodeScalars.count) else {
            return .failure(CourseEvalError(code: "VALIDATION_FAILED", message: "说明长度需在 5–1000 字之间"))
        }
        let result = await executeWithPoW { powToken, powSolution in
            await self.api.createGovernanceRequest(
                bearerToken: token,
                requestType: requestType,
                targetTeacherId: targetTeacherId,
                targetCourseId: targetCourseId,
                targetOfferingId: targetOfferingId,
                targetReviewId: targetReviewId,
                statement: trimmed,
                evidenceSummary: evidenceSummary,
                powToken: powToken,
                powSolution: powSolution
            )
        }
        switch result {
        case .success(let record):
            infoMessage = "纠错工单已提交，管理员将在后台核实"
            await loadMyGovernanceRequests()
            return .success(record)
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func withdrawGovernanceRequest(_ requestId: String) async -> CourseEvalResult<Void> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(CourseEvalError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.withdrawGovernanceRequest(bearerToken: token, requestId: requestId) {
        case .success:
            myGovernance = myGovernance.map { $0.id == requestId ? $0.withStatus("withdrawn") : $0 }
            infoMessage = "工单已撤回"
            return .success(())
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            return .failure(error)
        }
    }

    func loadMyReviews() async {
        guard let token = currentToken, !token.isEmpty else { return }
        loadingMyReviews = true
        defer { loadingMyReviews = false }
        switch await api.listMyReviews(bearerToken: token) {
        case .success(let response):
            myReviews = response.items
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            infoMessage = error.message
        }
    }

    func loadMyGovernanceRequests() async {
        guard let token = currentToken, !token.isEmpty else { return }
        loadingMyGovernance = true
        defer { loadingMyGovernance = false }
        switch await api.listMyGovernanceRequests(bearerToken: token) {
        case .success(let response):
            myGovernance = response.items
        case .failure(let error):
            handleAuthFailureIfNeeded(error.code)
            infoMessage = error.message
        }
    }

    func onAuthChanged() async {
        if currentToken?.isEmpty != false {
            myReviews = []
            myGovernance = []
        }
        guard let tid = activeTeacherId else { return }
        let off = activeTeacher?.offerings.first { $0.id == selectedOfferingFilterId }
        let groupName: String
        if off == nil, let key = selectedCourseGroupKey {
            groupName = groupOfferingsByCourse(activeTeacher?.offerings ?? []).first { $0.groupKey == key }?.courseName ?? ""
        } else {
            groupName = ""
        }
        await loadReviewsInternal(
            teacherId: tid,
            courseId: off?.courseId ?? "",
            courseName: groupName,
            termId: off?.termId ?? "",
            reset: true
        )
    }

    func clearMessages() {
        infoMessage = nil
        errorMessage = nil
    }

    private func acquirePoW() async -> CourseEvalResult<(token: String, solution: String)> {
        let challenge: EvalChallenge
        switch await api.fetchChallenge() {
        case .success(let value):
            challenge = value
        case .failure(let error):
            return .failure(error)
        }
        do {
            let solution = try await solveCommunityPoW(token: challenge.token, difficulty: challenge.difficulty)
            return .success((challenge.token, solution))
        } catch {
            return .failure(CourseEvalError(code: "POW_INVALID", message: "安全验证计算失败，请重试。"))
        }
    }

    private func executeWithPoW<T: Sendable>(
        _ block: (String?, String?) async -> CourseEvalResult<T>
    ) async -> CourseEvalResult<T> {
        var powToken: String?
        var powSolution: String?
        if meta.powRequired {
            switch await acquirePoW() {
            case .success(let pair):
                powToken = pair.token
                powSolution = pair.solution
            case .failure(let error):
                return .failure(error)
            }
        }
        let first = await block(powToken, powSolution)
        if case .failure(let error) = first,
           (error.code == "POW_INVALID" || error.code == "POW_EXPIRED"),
           powToken == nil {
            guard case .success(let pair) = await acquirePoW() else { return first }
            return await block(pair.token, pair.solution)
        }
        return first
    }

    private func handleAuthFailureIfNeeded(_ code: String) {
        if code == "AUTH_REQUIRED" || code == "USER_BANNED" {
            communityAuth.onSessionInvalidated()
            myReviews = []
            myGovernance = []
        }
    }
}
