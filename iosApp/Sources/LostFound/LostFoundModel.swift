import Foundation
import Observation

enum LostFoundFeedState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case error
}

/// Coordinates on-demand network fetches, filters, PoW submissions, and local manageToken sync.
/// Performs zero I/O or network calls during initialization.
@MainActor @Observable
final class LostFoundModel {
    private(set) var opened = false
    private(set) var showMyPosts = false
    private(set) var selectedType: LostFoundPostType?
    private(set) var selectedCampus: LostFoundCampus?
    private(set) var selectedCategory: LostFoundCategory?
    private(set) var searchQuery = ""
    private(set) var meta = LostFoundMeta()
    private(set) var metaLoaded = false
    private(set) var feedState: LostFoundFeedState = .idle
    private(set) var feedError: String?
    private(set) var items: [LostFoundPostSummary] = []
    private(set) var nextCursor = ""
    private(set) var loadingMore = false
    private(set) var refreshing = false
    private(set) var myPosts: [LostFoundMyPostRecord] = []
    private(set) var syncingMyPosts = false
    private(set) var detailLoading = false
    private(set) var detailError: String?
    private(set) var selectedDetail: LostFoundPostDetail?
    private(set) var selectedDetailPostId: String?
    private(set) var submittingPost = false
    private(set) var submittingReport = false
    private(set) var mutatingMyPostId: String?
    private(set) var defaultPublishCampus: LostFoundCampus = .tangdaowan

    @ObservationIgnored let api: LostFoundApiClient?
    @ObservationIgnored let imageLoader: LostFoundImageLoader?
    @ObservationIgnored private let localStore: LostFoundLocalStore
    @ObservationIgnored private let initialCampus: @MainActor () -> LostFoundCampus?
    @ObservationIgnored private let nowEpochSec: @Sendable () -> Int64
    @ObservationIgnored private let initError: String?

    init(
        api: LostFoundApiClient? = nil,
        localStore: LostFoundLocalStore? = nil,
        imageLoader: LostFoundImageLoader? = nil,
        initialCampus: @escaping @MainActor () -> LostFoundCampus? = { nil },
        nowEpochSec: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }
    ) {
        if let api {
            self.api = api
            self.imageLoader = imageLoader ?? LostFoundImageLoader(apiClient: api)
            self.initError = nil
        } else {
            do {
                let defaultApi = try LostFoundApiClient()
                self.api = defaultApi
                self.imageLoader = imageLoader ?? LostFoundImageLoader(apiClient: defaultApi)
                self.initError = nil
            } catch {
                self.api = nil
                self.imageLoader = nil
                self.initError = "失物招领服务地址配置无效"
            }
        }
        self.localStore = localStore ?? LostFoundLocalStore()
        self.initialCampus = initialCampus
        self.nowEpochSec = nowEpochSec
    }

    func openIfNeeded() async {
        guard !opened else { return }
        opened = true
        let preferred = initialCampus()
        selectedCampus = preferred
        defaultPublishCampus = preferred ?? .tangdaowan
        myPosts = await localStore.loadActive(nowSec: nowEpochSec())
        feedState = .loading
        feedError = nil
        await refreshAllInternal(isPullRefresh: false)
    }

    func refresh() async {
        refreshing = true
        feedError = nil
        await refreshAllInternal(isPullRefresh: true)
    }

    private func refreshAllInternal(isPullRefresh: Bool) async {
        defer { refreshing = false }
        guard let api else {
            feedState = .error
            feedError = initError ?? "无法连接失物招领服务"
            return
        }
        if case .success(let nextMeta) = await api.fetchMeta() {
            meta = nextMeta
            metaLoaded = true
        }
        await loadFirstPage(keepExistingOnError: isPullRefresh)
        if showMyPosts {
            await syncMyPostsInternal()
        }
    }

    func setShowMyPosts(_ show: Bool) async {
        showMyPosts = show
        if show {
            await syncMyPostsInternal()
        }
    }

    func setTypeFilter(_ type: LostFoundPostType?) async {
        guard selectedType != type else { return }
        selectedType = type
        feedState = .loading
        feedError = nil
        await loadFirstPage(keepExistingOnError: false)
    }

    func setCampusFilter(_ campus: LostFoundCampus?) async {
        guard selectedCampus != campus else { return }
        selectedCampus = campus
        if let campus { defaultPublishCampus = campus }
        feedState = .loading
        feedError = nil
        await loadFirstPage(keepExistingOnError: false)
    }

    func setCategoryFilter(_ category: LostFoundCategory?) async {
        guard selectedCategory != category else { return }
        selectedCategory = category
        feedState = .loading
        feedError = nil
        await loadFirstPage(keepExistingOnError: false)
    }

    func applySearchQuery(_ query: String) async {
        let trimmed = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard searchQuery != trimmed else { return }
        searchQuery = trimmed
        feedState = .loading
        feedError = nil
        await loadFirstPage(keepExistingOnError: false)
    }

    func loadMore() async {
        guard let api, !loadingMore, !nextCursor.isEmpty, feedState == .ready else { return }
        loadingMore = true
        defer { loadingMore = false }
        let reqType = selectedType
        let reqCampus = selectedCampus
        let reqCategory = selectedCategory
        let reqQuery = searchQuery
        let reqCursor = nextCursor
        switch await api.listPosts(
            type: reqType,
            campus: reqCampus,
            category: reqCategory,
            query: reqQuery,
            cursor: reqCursor
        ) {
        case .success(let page):
            guard selectedType == reqType,
                  selectedCampus == reqCampus,
                  selectedCategory == reqCategory,
                  searchQuery == reqQuery
            else { return }
            let existingIDs = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !existingIDs.contains($0.id) })
            nextCursor = page.nextCursor
        case .failure(let error):
            feedError = error.message
        }
    }

    func openDetail(postId: String) async {
        selectedDetailPostId = postId
        selectedDetail = nil
        detailLoading = true
        detailError = nil
        guard let api else {
            detailLoading = false
            detailError = initError ?? "无法连接失物招领服务"
            return
        }
        switch await api.getPostDetail(postId: postId) {
        case .success(let detail):
            guard selectedDetailPostId == postId else { return }
            selectedDetail = detail
            detailLoading = false
            detailError = nil
        case .failure(let error):
            guard selectedDetailPostId == postId else { return }
            detailLoading = false
            detailError = error.message
        }
    }

    func closeDetail() {
        selectedDetailPostId = nil
        selectedDetail = nil
        detailLoading = false
        detailError = nil
    }

    func submitPost(_ draft: LostFoundCreateDraft) async -> LostFoundResult<LostFoundCreateResponse> {
        if let localError = lostFoundValidateCreateDraft(draft) {
            return .failure(LostFoundFailure(code: .validationFailed, message: localError))
        }
        guard let api else {
            return .failure(LostFoundFailure(code: .networkError, message: initError ?? "无法连接失物招领服务"))
        }
        submittingPost = true
        defer { submittingPost = false }

        let challenge: LostFoundChallenge
        switch await api.fetchChallenge() {
        case .success(let value): challenge = value
        case .failure(let error): return .failure(error)
        }

        let solution: String
        do {
            solution = try await lostFoundSolvePoW(token: challenge.token, difficulty: challenge.difficulty)
        } catch {
            return .failure(LostFoundFailure(code: .powInvalid, message: "发布验证计算失败，请重试"))
        }

        let created: LostFoundCreateResponse
        switch await api.createPost(draft: draft, challengeToken: challenge.token, powSolution: solution) {
        case .success(let value): created = value
        case .failure(let error): return .failure(error)
        }

        let record = LostFoundMyPostRecord(
            id: created.id,
            manageToken: created.manageToken,
            type: draft.type,
            campus: draft.campus,
            category: draft.category,
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            status: created.status,
            createdAt: created.createdAt,
            expiresAt: created.expiresAt
        )
        myPosts = await localStore.saveNew(record, nowSec: nowEpochSec())
        if created.status == .published {
            await loadFirstPage(keepExistingOnError: true)
        }
        return .success(created)
    }

    func submitReport(
        postId: String,
        reason: LostFoundReportReason,
        note: String
    ) async -> LostFoundResult<LostFoundReportResult> {
        guard let api else {
            return .failure(LostFoundFailure(code: .networkError, message: initError ?? "无法连接失物招领服务"))
        }
        submittingReport = true
        defer { submittingReport = false }

        let challenge: LostFoundChallenge
        switch await api.fetchChallenge() {
        case .success(let value): challenge = value
        case .failure(let error): return .failure(error)
        }

        let solution: String
        do {
            solution = try await lostFoundSolvePoW(token: challenge.token, difficulty: challenge.difficulty)
        } catch {
            return .failure(LostFoundFailure(code: .powInvalid, message: "举报验证计算失败，请重试"))
        }

        let result = await api.reportPost(
            postId: postId,
            reason: reason,
            note: note,
            challengeToken: challenge.token,
            powSolution: solution
        )
        if case .success(let value) = result, value.folded {
            items.removeAll { $0.id == postId }
            if selectedDetailPostId == postId {
                closeDetail()
            }
        }
        return result
    }

    func resolveMyPost(postId: String) async -> LostFoundResult<Void> {
        guard let token = myPosts.first(where: { $0.id == postId })?.manageToken else {
            return .failure(LostFoundFailure(code: .invalidManageToken, message: "未找到本机管理凭证"))
        }
        guard let api else {
            return .failure(LostFoundFailure(code: .networkError, message: initError ?? "无法连接失物招领服务"))
        }
        mutatingMyPostId = postId
        defer { mutatingMyPostId = nil }
        switch await api.resolvePost(postId: postId, manageToken: token) {
        case .success:
            myPosts = await localStore.markResolved(postId: postId, nowSec: nowEpochSec())
            items.removeAll { $0.id == postId }
            if selectedDetailPostId == postId {
                closeDetail()
            }
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    func deleteMyPost(postId: String) async -> LostFoundResult<Void> {
        guard let token = myPosts.first(where: { $0.id == postId })?.manageToken else {
            return .failure(LostFoundFailure(code: .invalidManageToken, message: "未找到本机管理凭证"))
        }
        guard let api else {
            return .failure(LostFoundFailure(code: .networkError, message: initError ?? "无法连接失物招领服务"))
        }
        mutatingMyPostId = postId
        defer { mutatingMyPostId = nil }
        switch await api.deletePost(postId: postId, manageToken: token) {
        case .success:
            myPosts = await localStore.remove(postId: postId, nowSec: nowEpochSec())
            items.removeAll { $0.id == postId }
            if selectedDetailPostId == postId {
                closeDetail()
            }
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    func ownRecord(for postId: String) -> LostFoundMyPostRecord? {
        myPosts.first { $0.id == postId }
    }

    private func loadFirstPage(keepExistingOnError: Bool) async {
        guard let api else {
            feedState = .error
            feedError = initError ?? "无法连接失物招领服务"
            return
        }
        let reqType = selectedType
        let reqCampus = selectedCampus
        let reqCategory = selectedCategory
        let reqQuery = searchQuery

        switch await api.listPosts(
            type: reqType,
            campus: reqCampus,
            category: reqCategory,
            query: reqQuery,
            cursor: ""
        ) {
        case .success(let page):
            guard selectedType == reqType,
                  selectedCampus == reqCampus,
                  selectedCategory == reqCategory,
                  searchQuery == reqQuery
            else { return }
            feedState = .ready
            items = page.items
            nextCursor = page.nextCursor
            feedError = nil
        case .failure(let error):
            if keepExistingOnError && !items.isEmpty {
                feedError = error.message
            } else {
                feedState = .error
                items = []
                nextCursor = ""
                feedError = error.message
            }
        }
    }

    private func syncMyPostsInternal() async {
        let now = nowEpochSec()
        let active = await localStore.loadActive(nowSec: now)
        myPosts = active
        guard let api, !active.isEmpty else { return }
        syncingMyPosts = true
        defer { syncingMyPosts = false }

        var allUpdates: [LostFoundMyPostStatusItem] = []
        var offset = 0
        while offset < active.count {
            let end = min(offset + 20, active.count)
            let chunk = active[offset..<end].map {
                LostFoundMyPostStatusRequestItem(id: $0.id, manageToken: $0.manageToken)
            }
            offset = end
            switch await api.fetchMyPostsStatus(items: chunk) {
            case .success(let items):
                allUpdates.append(contentsOf: items)
            case .failure:
                return
            }
        }
        myPosts = await localStore.syncStatuses(allUpdates, nowSec: nowEpochSec())
    }
}
