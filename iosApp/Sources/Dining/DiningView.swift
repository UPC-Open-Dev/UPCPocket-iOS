import SwiftUI

struct DiningView: View {
    @Environment(\.isTabActive) private var isTabActive
    @Environment(\.appearance) private var appearance
    @Bindable var model: DiningModel
    let isRootTab: Bool

    @State private var showAuthSheet = false
    @State private var showAccountSheet = false
    @State private var composingStall: DiningStall?
    @State private var editingReview: DiningReview?

    private var isActive: Bool { isRootTab ? isTabActive : true }

    var body: some View {
        VStack(spacing: 0) {
            if isRootTab {
                rootHeader
                    .frame(maxWidth: 800)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
            }
            PageScroll(maxWidth: 800, isRootTab: isRootTab) {
                VStack(alignment: .leading, spacing: 12) {
                    if model.loadingCatalog {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if model.errorMessage != nil || model.isUsingCachedCatalog {
                        statusBanner
                    }
                    topControls
                    searchAndFilters
                    contentBody
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(isRootTab ? "" : "食堂评价")
        .toolbar {
            if !isRootTab {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    accountButton
                    refreshButton
                }
            }
        }
        .task(id: isActive) {
            guard isActive else { return }
            await model.activate()
        }
        .task(id: "\(isActive)|\(model.communityAuth.user?.id ?? "")") {
            guard isActive, model.communityAuth.user != nil else { return }
            await model.onAuthSuccessRefresh()
        }
        .sheet(isPresented: Binding(
            get: { model.activeStall != nil },
            set: { if !$0 { model.closeStall() } }
        )) {
            if let stall = model.activeStall {
                let list = model.filteredStalls
                let idx = list.firstIndex(where: { $0.id == stall.id })
                DiningDetailSheet(
                    stall: stall,
                    detail: model.activeDetail,
                    detailLoading: model.detailLoading,
                    reviews: model.reviews,
                    reviewsLoading: model.reviewsLoading,
                    hasMoreReviews: model.hasMoreReviews,
                    reviewSort: model.reviewSort,
                    isFavorite: model.favoriteStallIds.contains(stall.id),
                    currentUser: model.communityAuth.user,
                    imageLoader: model.imageLoader,
                    onDismiss: { model.closeStall() },
                    onPrevStall: idx.flatMap { i in i > 0 ? { Task { await model.openStall(list[i - 1].id) } } : nil },
                    onNextStall: idx.flatMap { i in i + 1 < list.count ? { Task { await model.openStall(list[i + 1].id) } } : nil },
                    onToggleFavorite: { Task { await model.toggleFavorite(stall.id) } },
                    onSortChange: { sort in Task { await model.switchReviewSort(sort) } },
                    onLoadMoreReviews: { Task { await model.loadMoreReviews() } },
                    onWriteReview: {
                        if model.communityAuth.user == nil {
                            showAuthSheet = true
                        } else {
                            editingReview = nil
                            composingStall = stall
                        }
                    },
                    onEditReview: { rev in
                        if model.communityAuth.user == nil {
                            showAuthSheet = true
                        } else {
                            editingReview = rev
                            composingStall = stall
                        }
                    },
                    onDeleteReview: { rev in
                        Task { _ = await model.deleteReview(reviewId: rev.id, stallId: stall.id) }
                    },
                    onToggleLike: { rev in
                        if model.communityAuth.user == nil {
                            showAuthSheet = true
                        } else {
                            Task { _ = await model.toggleLike(reviewId: rev.id, currentlyLiked: rev.likedByMe) }
                        }
                    },
                    onReportReview: { rev, reason, note in
                        if model.communityAuth.user == nil {
                            showAuthSheet = true
                        } else {
                            Task { _ = await model.reportReview(reviewId: rev.id, reason: reason, note: note) }
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showAuthSheet) {
            CommunityAuthSheet(auth: model.communityAuth) { _ in
                Task { await model.onAuthSuccessRefresh() }
            }
        }
        .sheet(isPresented: $showAccountSheet) {
            if let user = model.communityAuth.user {
                DiningAccountSheet(
                    user: user,
                    model: model,
                    onOpenStall: { stallId in Task { await model.openStall(stallId) } }
                )
            }
        }
        .sheet(item: $composingStall) { stall in
            DiningReviewComposerSheet(
                stall: stall,
                editingReview: editingReview,
                model: model,
                onSubmitted: { editingReview = nil }
            )
        }
    }

    private var rootHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                CampusPageTitle("食堂评价")
                if let canteen = model.catalog?.canteens.first?.name {
                    let floorCode = model.activeFloor.map { " · \($0.code)" } ?? ""
                    Text(canteen + floorCode)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            accountButton
            refreshButton
        }
    }

    private var accountButton: some View {
        Button {
            if model.communityAuth.user == nil {
                showAuthSheet = true
            } else {
                showAccountSheet = true
            }
        } label: {
            Text(model.communityAuth.user?.nickname ?? "登录")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
    }

    private var refreshButton: some View {
        Button {
            Task { await model.activate(forceRefresh: true) }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .accessibilityLabel("刷新")
    }

    private var statusBanner: some View {
        PocketCard {
            HStack(spacing: 10) {
                Text(bannerText)
                    .font(.caption)
                    .foregroundStyle(model.errorMessage != nil ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("重试") {
                    Task { await model.refreshCatalog() }
                }
                .font(.caption.weight(.semibold))
            }
        }
    }

    private var bannerText: String {
        if let err = model.errorMessage, model.isUsingCachedCatalog {
            return "网络不可用，当前显示离线目录缓存：\(err)"
        }
        return model.errorMessage ?? "正在使用离线目录缓存"
    }

    private var topControls: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.floors) { floor in
                        let selected = model.activeFloor?.id == floor.id && model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        PocketChip(title: floor.code, selected: selected, horizontalPadding: 12) {
                            model.selectedFloorId = floor.id
                            if !model.searchQuery.isEmpty { model.searchQuery = "" }
                        }
                    }
                }
            }
            Picker("视图", selection: $model.viewMode) {
                ForEach(DiningViewMode.allCases) { mode in
                    Text(mode.shortLabel).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 112)
        }
    }

    private var searchAndFilters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索档口、窗口号或菜品（跨楼层）", text: $model.searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !model.searchQuery.isEmpty {
                    Button { model.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    PocketChip(title: "只看收藏", selected: model.favoritesOnly, horizontalPadding: 12) {
                        model.favoritesOnly.toggle()
                    }
                    PocketChip(title: "全部", selected: model.selectedCategory == nil, horizontalPadding: 12) {
                        model.selectedCategory = nil
                    }
                    ForEach(model.availableCategories, id: \.self) { category in
                        PocketChip(
                            title: diningCategoryLabel(category),
                            selected: model.selectedCategory == category,
                            horizontalPadding: 12
                        ) {
                            model.selectedCategory = category
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        let query = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = model.filteredStalls
        if model.catalog == nil && !model.loadingCatalog {
            StatePanel(
                title: model.errorMessage != nil ? "暂未加载到食堂目录" : "暂无食堂数据",
                detail: model.errorMessage ?? "请稍后重试刷新。",
                icon: "fork.knife",
                actionLabel: "重新加载",
                isPrimaryAction: true,
                action: { Task { await model.refreshCatalog() } }
            )
        } else if filtered.isEmpty {
            StatePanel(
                title: "没有符合当前筛选条件的档口",
                detail: "换个关键词或重置筛选后再试。",
                icon: "magnifyingglass",
                actionLabel: query.isEmpty && model.selectedCategory == nil && !model.favoritesOnly ? nil : "重置筛选",
                action: {
                    model.searchQuery = ""
                    model.selectedCategory = nil
                    model.favoritesOnly = false
                }
            )
        } else if model.viewMode == .floorPlan,
                  query.isEmpty,
                  let floor = model.activeFloor,
                  !model.favoritesOnly,
                  model.selectedCategory == nil {
            DiningFloorPlanView(
                floor: floor,
                stalls: filtered,
                favorites: model.favoriteStallIds,
                onStallClick: { stall in Task { await model.openStall(stall.id) } },
                onToggleFavorite: { id in Task { await model.toggleFavorite(id) } }
            )
        } else {
            LazyVStack(spacing: 8) {
                ForEach(filtered) { stall in
                    DiningListStallRow(
                        stall: stall,
                        isFavorite: model.favoriteStallIds.contains(stall.id),
                        imageLoader: model.imageLoader,
                        onClick: { Task { await model.openStall(stall.id) } },
                        onToggleFavorite: { Task { await model.toggleFavorite(stall.id) } }
                    )
                }
            }
        }
    }
}

private struct DiningListStallRow: View {
    let stall: DiningStall
    let isFavorite: Bool
    let imageLoader: DiningImageLoader
    let onClick: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        let accent = diningCategoryAccentColor(stall.category)
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        HStack(spacing: 12) {
            DiningRemoteImage(
                relativePath: stall.coverPhotoUrl,
                imageLoader: imageLoader,
                maxEdgePx: 320
            )
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stall.code)
                        .font(.caption2.bold())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    Text(stall.shortName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                Text(stall.subtitle.isEmpty ? stall.zone : stall.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    if stall.refPrice > 0 {
                        Text("约 ¥\(stall.refPrice)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                    Text(formatDiningRatingBadge(stall))
                        .font(.caption2)
                        .foregroundStyle(stall.reviewCount > 0 ? gold : .secondary)
                }
            }
            Spacer(minLength: 0)
            DiningFavoriteStarButton(isFavorite: isFavorite, action: onToggleFavorite)
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: shape)
        .overlay(shape.strokeBorder(Color(.separator), lineWidth: 0.75))
        .contentShape(shape)
        .onTapGesture(perform: onClick)
    }
}
