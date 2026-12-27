import Foundation
import Observation

/// Stateful dining reviews controller. Zero network calls happen during init;
/// views invoke `activate()` only when visible/active.
@MainActor @Observable
final class DiningModel {
    private let api: DiningApiClient
    let communityAuth: CommunityAuthModel
    private let favoritesStore: DiningFavoritesStore
    private let catalogCacheStore: DiningCatalogCacheStore
    let imageLoader: DiningImageLoader

    private(set) var loadingCatalog = false
    private(set) var catalog: DiningCatalogSnapshot?
    private(set) var meta = DiningMeta()
    var selectedCanteenId = "zhushan"
    var selectedFloorId = ""
    var viewMode: DiningViewMode = .floorPlan
    var selectedCategory: String?
    var searchQuery = ""
    var favoritesOnly = false
    private(set) var favoriteStallIds: Set<String> = []
    private(set) var errorMessage: String?
    private(set) var isUsingCachedCatalog = false
    private(set) var infoMessage: String?

    private(set) var activeStallId: String?
    private(set) var activeDetail: DiningStallDetail?
    private(set) var detailLoading = false
    var reviewSort: DiningReviewSort = .latest
    private(set) var reviews: [DiningReview] = []
    private(set) var reviewsCursor = ""
    private(set) var reviewsLoading = false
    private(set) var myReviews: [DiningReview] = []
    private(set) var myReviewsLoading = false

    @ObservationIgnored private var localHydrated = false
    @ObservationIgnored private var activating = false
    @ObservationIgnored private var lastEtag = ""

    var hasMoreReviews: Bool { !reviewsCursor.isEmpty }
    private var currentToken: String? { communityAuth.currentToken }

    init(
        api: DiningApiClient? = nil,
        communityAuth: CommunityAuthModel,
        favoritesStore: DiningFavoritesStore = DiningFavoritesStore(),
        catalogCacheStore: DiningCatalogCacheStore = DiningCatalogCacheStore()
    ) {
        let resolvedApi = api ?? (try! DiningApiClient(baseUrl: diningDefaultBaseURL))
        self.api = resolvedApi
        self.communityAuth = communityAuth
        self.favoritesStore = favoritesStore
        self.catalogCacheStore = catalogCacheStore
        self.imageLoader = DiningImageLoader(api: resolvedApi)
    }

    var floors: [DiningFloor] { catalog?.floors ?? [] }

    var activeFloor: DiningFloor? {
        floors.first(where: { $0.id == selectedFloorId }) ?? floors.first
    }

    var availableCategories: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for stall in catalog?.stalls ?? [] {
            let cat = stall.category.uppercased()
            guard cat != "CLOSED", cat != "EMPTY", seen.insert(cat).inserted else { continue }
            result.append(cat)
        }
        return result
    }

    var filteredStalls: [DiningStall] {
        let allStalls = catalog?.stalls ?? []
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let floorId = activeFloor?.id
        return allStalls.filter { stall in
            let matchesFloor = !query.isEmpty || stall.floorId == floorId
            let matchesFav = !favoritesOnly || favoriteStallIds.contains(stall.id)
            let matchesCat = selectedCategory == nil || stall.category.caseInsensitiveCompare(selectedCategory!) == .orderedSame
            let matchesQuery: Bool
            if query.isEmpty {
                matchesQuery = true
            } else {
                matchesQuery = stall.shortName.lowercased().contains(query) ||
                    stall.fullName.lowercased().contains(query) ||
                    stall.code.lowercased().contains(query) ||
                    stall.zone.lowercased().contains(query) ||
                    stall.dishes.contains { $0.name.lowercased().contains(query) }
            }
            return matchesFloor && matchesFav && matchesCat && matchesQuery
        }
    }

    var activeStall: DiningStall? {
        guard let activeStallId else { return nil }
        return catalog?.stalls.first(where: { $0.id == activeStallId })
    }

    func activate(forceRefresh: Bool = false) async {
        guard !activating else { return }
        activating = true
        defer { activating = false }

        if !localHydrated {
            localHydrated = true
            favoriteStallIds = favoritesStore.load()
            if let cached = catalogCacheStore.load() {
                lastEtag = cached.etag
                catalog = cached.snapshot
                isUsingCachedCatalog = true
                if selectedFloorId.isEmpty {
                    selectedFloorId = cached.snapshot.floors.first(where: { $0.canteenId == selectedCanteenId })?.id
                        ?? cached.snapshot.floors.first?.id
                        ?? ""
                }
            }
        }

        if forceRefresh || catalog == nil || isUsingCachedCatalog {
            await refreshCatalog()
        }
        await refreshMeta()
        await communityAuth.hydrate(forceRefreshMeta: forceRefresh)
        if let token = currentToken, !token.isEmpty {
            await refreshFavoritesIfSignedIn()
        }
    }

    func refreshCatalog() async {
        loadingCatalog = true
        errorMessage = nil
        let etagToSend = (catalog != nil && !lastEtag.isEmpty) ? lastEtag : nil
        switch await api.fetchCatalog(ifNoneMatch: etagToSend) {
        case .updated(let snapshot, let etag):
            lastEtag = etag
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            catalogCacheStore.save(DiningCatalogCacheEntry(etag: etag, snapshot: snapshot, cachedAtMs: nowMs))
            catalog = snapshot
            if !snapshot.floors.contains(where: { $0.id == selectedFloorId }) {
                selectedFloorId = snapshot.floors.first(where: { $0.canteenId == selectedCanteenId })?.id
                    ?? snapshot.floors.first?.id
                    ?? ""
            }
            isUsingCachedCatalog = false
            loadingCatalog = false
            errorMessage = nil
        case .notModified:
            loadingCatalog = false
            isUsingCachedCatalog = false
            errorMessage = nil
        case .failure(let error):
            loadingCatalog = false
            isUsingCachedCatalog = catalog != nil
            errorMessage = error.message
        }
    }

    private func refreshMeta() async {
        if case .success(let fetched) = await api.fetchMeta() {
            meta = fetched
        }
    }

    func onAuthSuccessRefresh() async {
        await refreshFavoritesIfSignedIn()
        if let stallId = activeStallId {
            await loadReviews(stallId: stallId, sort: reviewSort, reset: true)
        }
    }

    func onSignedOutOrDeleted() async {
        myReviews = []
        if let stallId = activeStallId {
            await loadReviews(stallId: stallId, sort: reviewSort, reset: true)
        }
    }

    func clearMessages() {
        infoMessage = nil
        errorMessage = nil
    }

    func toggleFavorite(_ stallId: String) async {
        let adding = !favoriteStallIds.contains(stallId)
        if adding {
            favoriteStallIds.insert(stallId)
        } else {
            favoriteStallIds.remove(stallId)
        }
        favoritesStore.save(favoriteStallIds)
        guard let token = currentToken, !token.isEmpty else { return }
        if case .failure(let error) = await api.setFavorite(bearerToken: token, stallId: stallId, favorite: adding) {
            handleAuthInvalidIfNeeded(error.code)
        }
    }

    func openStall(_ stallId: String) async {
        activeStallId = stallId
        activeDetail = nil
        detailLoading = true
        reviews = []
        reviewsCursor = ""
        switch await api.fetchStallDetail(stallId: stallId) {
        case .success(let detail):
            activeDetail = detail
            detailLoading = false
        case .failure(let error):
            detailLoading = false
            infoMessage = error.message
        }
        await loadReviews(stallId: stallId, sort: reviewSort, reset: true)
    }

    func closeStall() {
        activeStallId = nil
        activeDetail = nil
        reviews = []
        reviewsCursor = ""
    }

    func switchReviewSort(_ sort: DiningReviewSort) async {
        guard let stallId = activeStallId else { return }
        reviewSort = sort
        await loadReviews(stallId: stallId, sort: sort, reset: true)
    }

    func loadMoreReviews() async {
        guard let stallId = activeStallId, !reviewsCursor.isEmpty, !reviewsLoading else { return }
        await loadReviews(stallId: stallId, sort: reviewSort, reset: false, cursor: reviewsCursor)
    }

    func submitReview(
        stallId: String,
        editingReviewId: String?,
        draft: DiningReviewDraft,
        images: [CompressedUploadImage]
    ) async -> DiningResult<DiningReviewWriteResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(DiningError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        let check = validateDiningReviewDraft(draft, maxImages: meta.maxImages, newImageCount: images.count)
        if let err = check.error {
            return .failure(DiningError(code: "VALIDATION_FAILED", message: err))
        }
        let result: DiningResult<DiningReviewWriteResponse>
        if let editingReviewId {
            result = await api.updateReview(
                bearerToken: token,
                reviewId: editingReviewId,
                draft: draft,
                spentYuan: check.spentYuan,
                images: images
            )
        } else {
            result = await api.createReview(
                bearerToken: token,
                stallId: stallId,
                draft: draft,
                spentYuan: check.spentYuan,
                images: images
            )
        }
        switch result {
        case .success(let response):
            applyStallSummary(response.stallSummary)
            if activeStallId == stallId {
                await loadReviews(stallId: stallId, sort: reviewSort, reset: true)
                if case .success(let detail) = await api.fetchStallDetail(stallId: stallId) {
                    activeDetail = detail
                }
            }
            infoMessage = response.message.isEmpty ? "评价已提交" : response.message
            return .success(response)
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
            return .failure(error)
        }
    }

    func deleteReview(reviewId: String, stallId: String) async -> DiningResult<Void> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(DiningError(code: "AUTH_REQUIRED", message: "请先登录"))
        }
        switch await api.deleteReview(bearerToken: token, reviewId: reviewId) {
        case .success(let response):
            applyStallSummary(response.stallSummary)
            reviews.removeAll { $0.id == reviewId }
            myReviews.removeAll { $0.id == reviewId }
            infoMessage = "评价已删除"
            if activeStallId == stallId,
               case .success(let detail) = await api.fetchStallDetail(stallId: stallId) {
                activeDetail = detail
            }
            return .success(())
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
            return .failure(error)
        }
    }

    func loadMyReviews() async {
        guard let token = currentToken, !token.isEmpty else { return }
        myReviewsLoading = true
        defer { myReviewsLoading = false }
        switch await api.listMyReviews(bearerToken: token) {
        case .success(let page):
            myReviews = page.items
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
            infoMessage = error.message
        }
    }

    func toggleLike(reviewId: String, currentlyLiked: Bool) async -> DiningResult<DiningLikeResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(DiningError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.setReviewLike(bearerToken: token, reviewId: reviewId, like: !currentlyLiked) {
        case .success(let response):
            reviews = reviews.map { review in
                review.id == reviewId
                    ? review.withLike(liked: response.liked, likeCount: response.likeCount)
                    : review
            }
            return .success(response)
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
            return .failure(error)
        }
    }

    func reportReview(
        reviewId: String,
        reason: DiningReportReason,
        note: String
    ) async -> DiningResult<DiningReportResponse> {
        guard let token = currentToken, !token.isEmpty else {
            return .failure(DiningError(code: "AUTH_REQUIRED", message: "请先登录校园评价账号"))
        }
        switch await api.reportReview(bearerToken: token, reviewId: reviewId, reason: reason, note: note) {
        case .success(let response):
            if response.folded {
                reviews.removeAll { $0.id == reviewId }
                infoMessage = "感谢反馈，该评价已折叠待管理员复核"
                if let stallId = activeStallId,
                   case .success(let detail) = await api.fetchStallDetail(stallId: stallId) {
                    activeDetail = detail
                    applyStallSummary(DiningStallSummary(
                        id: detail.id,
                        avgScore: detail.avgScore,
                        avgTaste: detail.avgTaste,
                        avgValue: detail.avgValue,
                        avgSpeed: detail.avgSpeed,
                        reviewCount: detail.reviewCount
                    ))
                }
            } else {
                infoMessage = "已提交举报"
            }
            return .success(response)
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
            return .failure(error)
        }
    }

    private func refreshFavoritesIfSignedIn() async {
        guard let token = currentToken, !token.isEmpty else { return }
        switch await api.listFavorites(bearerToken: token) {
        case .success(let response):
            let remote = Set(response.stallIds)
            let localOnly = favoriteStallIds.subtracting(remote)
            for id in localOnly {
                _ = await api.setFavorite(bearerToken: token, stallId: id, favorite: true)
            }
            let merged = remote.union(localOnly)
            favoriteStallIds = merged
            favoritesStore.save(merged)
        case .failure(let error):
            handleAuthInvalidIfNeeded(error.code)
        }
    }

    private func loadReviews(stallId: String, sort: DiningReviewSort, reset: Bool, cursor: String = "") async {
        reviewsLoading = true
        defer { reviewsLoading = false }
        switch await api.listStallReviews(
            stallId: stallId,
            sort: sort,
            cursor: cursor,
            bearerToken: currentToken
        ) {
        case .success(let page):
            if reset {
                reviews = page.items
            } else {
                let existingIds = Set(reviews.map(\.id))
                reviews.append(contentsOf: page.items.filter { !existingIds.contains($0.id) })
            }
            reviewsCursor = page.nextCursor
        case .failure(let error):
            infoMessage = error.message
        }
    }

    private func applyStallSummary(_ summary: DiningStallSummary) {
        guard let current = catalog else { return }
        let updatedStalls = current.stalls.map { stall in
            stall.id == summary.id ? stall.applying(summary) : stall
        }
        catalog = DiningCatalogSnapshot(
            version: current.version,
            campuses: current.campuses,
            canteens: current.canteens,
            floors: current.floors,
            stalls: updatedStalls
        )
    }

    private func handleAuthInvalidIfNeeded(_ code: String) {
        if code == "AUTH_REQUIRED" || code == "USER_BANNED" {
            communityAuth.onSessionInvalidated()
            myReviews = []
        }
    }
}
