import SwiftUI

struct DiningDetailSheet: View {
    let stall: DiningStall
    let detail: DiningStallDetail?
    let detailLoading: Bool
    let reviews: [DiningReview]
    let reviewsLoading: Bool
    let hasMoreReviews: Bool
    let reviewSort: DiningReviewSort
    let isFavorite: Bool
    let currentUser: CommunityUser?
    let imageLoader: DiningImageLoader
    let onDismiss: () -> Void
    let onPrevStall: (() -> Void)?
    let onNextStall: (() -> Void)?
    let onToggleFavorite: () -> Void
    let onSortChange: (DiningReviewSort) -> Void
    let onLoadMoreReviews: () -> Void
    let onWriteReview: () -> Void
    let onEditReview: (DiningReview) -> Void
    let onDeleteReview: (DiningReview) -> Void
    let onToggleLike: (DiningReview) -> Void
    let onReportReview: (DiningReview, DiningReportReason, String) -> Void

    @State private var previewPhotoPath: String?
    @State private var reportingReview: DiningReview?
    @State private var deletingReview: DiningReview?

    private var coverUrl: String {
        let d = detail?.coverPhotoUrl ?? ""
        return d.isEmpty ? stall.coverPhotoUrl : d
    }

    private var fullName: String {
        let d = detail?.fullName ?? ""
        if !d.isEmpty { return d }
        return stall.fullName.isEmpty ? stall.shortName : stall.fullName
    }

    private var dishes: [DiningDish] {
        let d = detail?.dishes ?? []
        return d.isEmpty ? stall.dishes : d
    }

    private var avgScore: Double? { detail?.avgScore ?? stall.avgScore }
    private var avgTaste: Double? { detail?.avgTaste ?? stall.avgTaste }
    private var avgValue: Double? { detail?.avgValue ?? stall.avgValue }
    private var avgSpeed: Double? { detail?.avgSpeed ?? stall.avgSpeed }
    private var reviewCount: Int { detail?.reviewCount ?? stall.reviewCount }
    private var summary: String {
        let d = detail?.summary ?? ""
        return d.isEmpty ? stall.summary : d
    }
    private var myActiveReview: DiningReview? { reviews.first(where: \.isMine) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    DiningRemoteImage(
                        relativePath: coverUrl,
                        imageLoader: imageLoader,
                        maxEdgePx: 1080
                    )
                    .frame(height: 200)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture {
                        if !coverUrl.isEmpty { previewPhotoPath = coverUrl }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(fullName).font(.title2.bold())
                        if !summary.isEmpty {
                            Text(summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if detailLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }

                    scoreCard

                    if !dishes.isEmpty {
                        dishesCard
                    }

                    HStack {
                        Text("同学食评").font(.headline)
                        Spacer()
                        Picker("排序", selection: Binding(
                            get: { reviewSort },
                            set: { onSortChange($0) }
                        )) {
                            ForEach(DiningReviewSort.allCases) { sort in
                                Text(sort.label).tag(sort)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 150)
                    }

                    if reviews.isEmpty && !reviewsLoading {
                        Text("还没有已发布的评价，来分享第一份真实体验吧。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(reviews) { review in
                            DiningReviewCard(
                                review: review,
                                imageLoader: imageLoader,
                                onImageTap: { previewPhotoPath = $0 },
                                onToggleLike: { onToggleLike(review) },
                                onEdit: { onEditReview(review) },
                                onDelete: { deletingReview = review },
                                onReport: { reportingReview = review }
                            )
                        }
                    }

                    if reviewsLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if hasMoreReviews {
                        Button("加载更多评价", action: onLoadMoreReviews)
                            .pocketSecondaryButton()
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
            }
            .navigationTitle("\(stall.code) · \(stall.shortName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onDismiss)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { onPrevStall?() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(onPrevStall == nil)
                    .accessibilityLabel("上一档口")
                    Button { onNextStall?() } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(onNextStall == nil)
                    .accessibilityLabel("下一档口")
                    DiningFavoriteStarButton(isFavorite: isFavorite, action: onToggleFavorite)
                }
            }
        }
        .sheet(item: Binding(
            get: { previewPhotoPath.map { PhotoPathItem(path: $0) } },
            set: { previewPhotoPath = $0?.path }
        )) { item in
            DiningFullscreenImageSheet(relativePath: item.path, imageLoader: imageLoader)
        }
        .sheet(item: $reportingReview) { target in
            DiningReportReviewSheet(
                onSubmit: { reason, note in
                    reportingReview = nil
                    onReportReview(target, reason, note)
                }
            )
        }
        .confirmationDialog(
            "删除这条评价？",
            isPresented: Binding(get: { deletingReview != nil }, set: { if !$0 { deletingReview = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = deletingReview {
                    deletingReview = nil
                    onDeleteReview(target)
                }
            }
            Button("取消", role: .cancel) { deletingReview = nil }
        } message: {
            Text("删除后评价与图片会立即撤下，之后仍可重新评价该档口。")
        }
    }

    private var scoreCard: some View {
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        return PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reviewCount > 0 && avgScore != nil
                             ? String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), avgScore!)
                             : "暂无评分")
                            .font(.title.bold())
                            .foregroundStyle(reviewCount > 0 ? gold : .secondary)
                        Text(reviewCount > 0 ? "共 \(reviewCount) 条真实同学评价" : "欢迎写下第一条真实评价")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(ctaTitle) {
                        if let mine = myActiveReview { onEditReview(mine) } else { onWriteReview() }
                    }
                    .pocketPrimaryButton()
                }
                if reviewCount > 0 {
                    Divider()
                    dimensionRow("口味口碑", value: avgTaste)
                    dimensionRow("性价比", value: avgValue)
                    dimensionRow("出餐速度", value: avgSpeed)
                }
            }
        }
    }

    private var ctaTitle: String {
        if currentUser == nil { return "登录后评价" }
        return myActiveReview != nil ? "编辑我的评价" : "写评价"
    }

    private var dishesCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("参考菜单").font(.subheadline.weight(.semibold))
                ForEach(dishes) { dish in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dish.name).font(.subheadline)
                            if !dish.note.isEmpty {
                                Text(dish.note).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if !dish.priceText.isEmpty {
                            Text(dish.priceText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
    }

    private func dimensionRow(_ label: String, value: Double?) -> some View {
        let ratio = min(max((value ?? 0) / 5.0, 0), 1)
        return HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            ProgressView(value: ratio)
            Text(value.map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "-")
                .font(.caption.weight(.semibold))
                .frame(width: 28, alignment: .trailing)
        }
    }
}

private struct PhotoPathItem: Identifiable {
    let path: String
    var id: String { path }
}

private struct DiningReviewCard: View {
    let review: DiningReview
    let imageLoader: DiningImageLoader
    let onImageTap: (String) -> Void
    let onToggleLike: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onReport: () -> Void

    var body: some View {
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        let rose = Color(red: 0xE1 / 255, green: 0x1D / 255, blue: 0x48 / 255)
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(review.authorNickname.isEmpty ? "校园食客" : review.authorNickname)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "★ %.1f", locale: Locale(identifier: "en_US_POSIX"), review.overallScore))
                        .font(.subheadline.bold())
                        .foregroundStyle(gold)
                }
                Text(metaLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(review.content)
                    .font(.subheadline)
                if !review.images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(review.images) { img in
                                DiningRemoteImage(
                                    relativePath: img.thumbUrl,
                                    imageLoader: imageLoader,
                                    maxEdgePx: 420
                                )
                                .frame(width: 84, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .onTapGesture { onImageTap(img.fullUrl) }
                            }
                        }
                    }
                }
                HStack {
                    Button(action: onToggleLike) {
                        HStack(spacing: 4) {
                            Image(systemName: review.likedByMe ? "heart.fill" : "heart")
                                .font(.caption)
                            Text(review.likeCount > 0 ? "\(review.likeCount)" : "有用")
                                .font(.caption)
                        }
                        .foregroundStyle(review.likedByMe ? rose : .secondary)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if review.isMine {
                        Button("编辑", action: onEdit).font(.caption)
                        Button("删除", role: .destructive, action: onDelete).font(.caption)
                    } else {
                        Button("举报", action: onReport).font(.caption)
                    }
                }
            }
        }
    }

    private var metaLine: String {
        var parts = [
            "口味 \(review.tasteScore)",
            "性价比 \(review.valueScore)",
            "速度 \(review.speedScore)",
        ]
        if let spent = review.spentYuan {
            parts.append("人均 ¥\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), spent))")
        }
        if !review.recommendedDish.isEmpty {
            parts.append("推荐 \(review.recommendedDish)")
        }
        return parts.joined(separator: " · ")
    }
}

private struct DiningReportReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSubmit: (DiningReportReason, String) -> Void

    @State private var reason: DiningReportReason = .spam
    @State private var note = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Picker("举报原因", selection: $reason) {
                    ForEach(DiningReportReason.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.wheel)
                .frame(maxHeight: 140)
                TextField("补充说明（选填）", text: $note)
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: note) { _, next in
                        if next.count > 200 { note = String(next.prefix(200)) }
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
