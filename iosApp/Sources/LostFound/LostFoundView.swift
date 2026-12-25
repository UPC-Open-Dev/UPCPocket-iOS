import PhotosUI
import SwiftUI
import UIKit

private struct LostFoundSheetID: Identifiable {
    let id: String
}

struct LostFoundView: View {
    @Bindable var model: LostFoundModel
    @Environment(\.appearance) private var appearance
    @Environment(\.toastCenter) private var toastCenter

    @State private var searchDraft = ""
    @State private var showPublishSheet = false
    @State private var publishError: String?
    @State private var previewImagePath: LostFoundSheetID?
    @State private var reportTarget: LostFoundSheetID?
    @State private var reportError: String?
    @State private var confirmResolveID: String?
    @State private var confirmDeleteID: String?

    private var canPublish: Bool {
        model.meta.serviceMode != .readOnly
    }

    private var showModeBanner: Bool {
        model.metaLoaded && model.meta.serviceMode != .normal
    }

    private var nowSec: Int64 {
        Int64(Date().timeIntervalSince1970)
    }

    private var detailBinding: Binding<LostFoundSheetID?> {
        Binding(
            get: { model.selectedDetailPostId.map(LostFoundSheetID.init(id:)) },
            set: { next in
                if next == nil {
                    model.closeDetail()
                }
            }
        )
    }

    var body: some View {
        PageScroll(maxWidth: 760) {
            VStack(alignment: .leading, spacing: 12) {
                if showModeBanner {
                    serviceModeBanner(model.meta.serviceMode)
                }
                if model.showMyPosts {
                    myPostsContent
                } else {
                    feedContent
                }
            }
        }
        .refreshable {
            await model.refresh()
        }
        .navigationTitle(model.showMyPosts ? "我发布的" : "失物招领")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await model.setShowMyPosts(!model.showMyPosts) }
                } label: {
                    Image(systemName: model.showMyPosts ? "shippingbox" : "person.text.rectangle")
                }
                .accessibilityLabel(model.showMyPosts ? "返回失物招领广场" : "我发布的")

                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新")

                if canPublish {
                    Button {
                        publishError = nil
                        showPublishSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("发布信息")
                }
            }
        }
        .task {
            await model.openIfNeeded()
        }
        .sheet(item: detailBinding) { target in
            LostFoundDetailSheet(
                loading: model.detailLoading,
                error: model.detailError,
                detail: model.selectedDetail,
                nowSec: nowSec,
                imageLoader: model.imageLoader,
                isOwner: model.ownRecord(for: target.id) != nil,
                busy: model.mutatingMyPostId == target.id,
                onRetry: {
                    Task { await model.openDetail(postId: target.id) }
                },
                onCopyContact: { contact in
                    UIPasteboard.general.string = contact
                    toastCenter.showStatus("已复制联系方式", icon: "doc.on.doc")
                },
                onPreviewImage: { path in
                    previewImagePath = LostFoundSheetID(id: path)
                },
                onReport: {
                    reportError = nil
                    reportTarget = target
                },
                onResolve: {
                    confirmResolveID = target.id
                },
                onDelete: {
                    confirmDeleteID = target.id
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPublishSheet) {
            LostFoundPublishSheet(
                defaultCampus: model.defaultPublishCampus,
                imagesAllowed: model.meta.imagesAllowed,
                maxImages: min(max(model.meta.maxImages, 0), lostFoundMaxImages),
                submitting: model.submittingPost,
                errorMessage: publishError,
                onClearError: { publishError = nil },
                onLocalError: { publishError = $0 },
                onCancel: {
                    publishError = nil
                    showPublishSheet = false
                },
                onSubmit: { draft in
                    publishError = nil
                    Task {
                        switch await model.submitPost(draft) {
                        case .success(let created):
                            publishError = nil
                            showPublishSheet = false
                            let notice = created.notice.isEmpty ? "发布成功，内容将保留 \(lostFoundRetentionDays) 天" : created.notice
                            toastCenter.showStatus(notice, icon: "checkmark.circle.fill")
                        case .failure(let failure):
                            publishError = failure.message
                        }
                    }
                }
            )
            .interactiveDismissDisabled(model.submittingPost)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $reportTarget) { target in
            LostFoundReportSheet(
                submitting: model.submittingReport,
                errorMessage: reportError,
                onClearError: { reportError = nil },
                onDismiss: {
                    if !model.submittingReport {
                        reportError = nil
                        reportTarget = nil
                    }
                },
                onSubmit: { reason, note in
                    reportError = nil
                    Task {
                        switch await model.submitReport(postId: target.id, reason: reason, note: note) {
                        case .success(let result):
                            reportError = nil
                            reportTarget = nil
                            toastCenter.showStatus(
                                result.folded ? "已收到举报，该信息已暂时折叠待复核" : "已提交举报，感谢反馈",
                                icon: "flag.fill"
                            )
                        case .failure(let failure):
                            reportError = failure.message
                        }
                    }
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "确认标记已完成？",
            isPresented: Binding(
                get: { confirmResolveID != nil },
                set: { if !$0 { confirmResolveID = nil } }
            )
        ) {
            Button("取消", role: .cancel) { confirmResolveID = nil }
            Button("确认下架") {
                guard let id = confirmResolveID else { return }
                confirmResolveID = nil
                Task {
                    switch await model.resolveMyPost(postId: id) {
                    case .success:
                        toastCenter.showStatus("已下架并标记为已完成", icon: "checkmark.circle.fill")
                    case .failure(let failure):
                        toastCenter.showStatus(failure.message, icon: "exclamationmark.triangle")
                    }
                }
            }
        } message: {
            Text("标记「已找回 / 已归还」后，该信息将立即从失物招领广场下架。")
        }
        .alert(
            "确认删除这条信息？",
            isPresented: Binding(
                get: { confirmDeleteID != nil },
                set: { if !$0 { confirmDeleteID = nil } }
            )
        ) {
            Button("取消", role: .cancel) { confirmDeleteID = nil }
            Button("删除", role: .destructive) {
                guard let id = confirmDeleteID else { return }
                confirmDeleteID = nil
                Task {
                    switch await model.deleteMyPost(postId: id) {
                    case .success:
                        toastCenter.showStatus("已删除", icon: "trash")
                    case .failure(let failure):
                        toastCenter.showStatus(failure.message, icon: "exclamationmark.triangle")
                    }
                }
            }
        } message: {
            Text("删除后正文与关联图片将立即清除，且无法恢复。")
        }
        .fullScreenCover(item: $previewImagePath) { item in
            LostFoundImagePreviewCover(relativePath: item.id, imageLoader: model.imageLoader) {
                previewImagePath = nil
            }
        }
    }

    private func serviceModeBanner(_ mode: LostFoundServiceMode) -> some View {
        let message: String = switch mode {
        case .preReviewAll: "当前处于全量先审模式，新发布内容经审核通过后展示。"
        case .textOnly: "当前暂不支持上传图片，仅保留纯文字发布与浏览。"
        case .readOnly: "服务当前处于只读维护状态，暂不支持发布或举报。"
        case .normal: ""
        }
        return PocketCard {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var feedContent: some View {
        Picker("信息类型", selection: Binding(
            get: { model.selectedType },
            set: { next in Task { await model.setTypeFilter(next) } }
        )) {
            Text("全部").tag(LostFoundPostType?.none)
            Text("寻物").tag(LostFoundPostType?.some(.lost))
            Text("招领").tag(LostFoundPostType?.some(.found))
        }
        .pickerStyle(.segmented)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PocketChip(title: "全部校区", selected: model.selectedCampus == nil) {
                    Task { await model.setCampusFilter(nil) }
                }
                ForEach(LostFoundCampus.allCases) { campus in
                    PocketChip(title: campus.label, selected: model.selectedCampus == campus) {
                        Task { await model.setCampusFilter(campus) }
                    }
                }
            }
        }
        .pocketHorizontalScrollFade()

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PocketChip(title: "全部分类", selected: model.selectedCategory == nil) {
                    Task { await model.setCategoryFilter(nil) }
                }
                ForEach(LostFoundCategory.allCases) { category in
                    PocketChip(title: category.label, selected: model.selectedCategory == category) {
                        Task { await model.setCategoryFilter(category) }
                    }
                }
            }
        }
        .pocketHorizontalScrollFade()

        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索物品或地点", text: $searchDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onChange(of: searchDraft) { _, newValue in
                        if newValue.count > 32 {
                            searchDraft = String(newValue.prefix(32))
                        }
                    }
                    .onSubmit {
                        Task { await model.applySearchQuery(searchDraft) }
                    }
                if !searchDraft.isEmpty {
                    Button {
                        searchDraft = ""
                        Task { await model.applySearchQuery("") }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .modifier(PocketSurface(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), role: .control))

            Button("搜索") {
                Task { await model.applySearchQuery(searchDraft) }
            }
            .pocketSecondaryButton()
        }

        switch model.feedState {
        case .idle, .loading:
            BusyPanel(title: "正在加载失物招领…")
        case .error:
            StatePanel(
                title: "暂时无法加载失物招领",
                detail: model.feedError ?? "请检查网络连接后重试。",
                icon: "shippingbox",
                actionLabel: "重试",
                isPrimaryAction: true
            ) {
                Task { await model.refresh() }
            }
        case .ready:
            if model.items.isEmpty {
                let hasFilter = !model.searchQuery.isEmpty || model.selectedCategory != nil
                StatePanel(
                    title: "暂无符合条件的信息",
                    detail: "内容仅保留 \(lostFoundRetentionDays) 天，可尝试切换校区、分类或清空搜索。",
                    icon: "shippingbox",
                    actionLabel: hasFilter ? "重置筛选" : nil
                ) {
                    searchDraft = ""
                    Task {
                        await model.setCategoryFilter(nil)
                        await model.applySearchQuery("")
                    }
                }
            } else {
                LazyVStack(spacing: 10) {
                    if let feedError = model.feedError, !feedError.isEmpty {
                        PocketCard {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                Text(feedError)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    ForEach(model.items) { item in
                        LostFoundSummaryCard(
                            item: item,
                            nowSec: nowSec,
                            imageLoader: model.imageLoader
                        ) {
                            Task { await model.openDetail(postId: item.id) }
                        }
                    }
                    if !model.nextCursor.isEmpty {
                        Button(model.loadingMore ? "加载中…" : "加载更多") {
                            Task { await model.loadMore() }
                        }
                        .pocketSecondaryButton()
                        .disabled(model.loadingMore)
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var myPostsContent: some View {
        Text("本机保存的发布凭证独立于学校账号，信息自发布起 \(lostFoundRetentionDays) 天后自动删除。")
            .font(.caption)
            .foregroundStyle(.secondary)

        if model.syncingMyPosts && model.myPosts.isEmpty {
            BusyPanel(title: "正在同步我发布的…")
        } else if model.myPosts.isEmpty {
            StatePanel(
                title: "暂无本机发布记录",
                detail: "在本机发布的寻物或招领信息会出现在这里，支持提前标记已找回或删除。",
                icon: "person.text.rectangle",
                actionLabel: canPublish ? "去发布" : nil,
                isPrimaryAction: canPublish
            ) {
                publishError = nil
                showPublishSheet = true
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(model.myPosts) { record in
                    LostFoundMyPostCard(
                        record: record,
                        nowSec: nowSec,
                        busy: model.mutatingMyPostId == record.id,
                        onOpenDetail: record.status == .published ? {
                            Task { await model.openDetail(postId: record.id) }
                        } : nil,
                        onResolve: { confirmResolveID = record.id },
                        onDelete: { confirmDeleteID = record.id }
                    )
                }
            }
        }
    }
}

private struct LostFoundTypePill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

private struct LostFoundSummaryCard: View {
    let item: LostFoundPostSummary
    let nowSec: Int64
    let imageLoader: LostFoundImageLoader?
    let action: () -> Void

    private var typeTint: Color {
        item.type == .found ? .teal : .orange
    }

    var body: some View {
        Button(action: action) {
            PocketCard {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            LostFoundTypePill(text: item.type.label, tint: typeTint)
                            Text("\(item.campus.label) · \(item.category.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(item.type == .found ? "拾获：" : "遗失：")\(item.location)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            Text(lostFoundFormatShortTime(item.createdAt))
                            Text(lostFoundFormatRemainingDays(expiresAtSec: item.expiresAt, nowSec: nowSec))
                            if item.imageCount > 1 {
                                Text("\(item.imageCount) 图")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if !item.thumbnailUrl.isEmpty {
                        LostFoundRemoteImage(
                            relativePath: item.thumbnailUrl,
                            imageLoader: imageLoader,
                            maxEdgePx: 360,
                            size: CGSize(width: 76, height: 76)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct LostFoundMyPostCard: View {
    let record: LostFoundMyPostRecord
    let nowSec: Int64
    let busy: Bool
    let onOpenDetail: (() -> Void)?
    let onResolve: () -> Void
    let onDelete: () -> Void

    private var canResolve: Bool {
        record.status == .published || record.status == .foldedByReports
    }

    private var statusTint: Color {
        switch record.status {
        case .published: .teal
        case .pendingReview: .orange
        case .foldedByReports, .rejected: .red
        case .resolved, .removed, .expired: .secondary
        }
    }

    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    LostFoundTypePill(text: record.status.label, tint: statusTint)
                    Text("\(record.type.label) · \(record.campus.label) · \(record.category.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(record.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text("\(lostFoundFormatShortTime(record.createdAt)) · \(lostFoundFormatRemainingDays(expiresAtSec: record.expiresAt, nowSec: nowSec))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if record.status == .foldedByReports {
                    Text("该信息收到多次举报已暂时隐藏，等待管理员复核。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                HStack(spacing: 8) {
                    if let onOpenDetail {
                        Button("查看详情", action: onOpenDetail)
                            .pocketSecondaryButton()
                            .disabled(busy)
                    }
                    if canResolve {
                        Button(record.type == .found ? "已归还" : "已找回", action: onResolve)
                            .pocketSecondaryButton()
                            .disabled(busy)
                    }
                    Spacer()
                    Button(busy ? "处理中…" : "删除", role: .destructive, action: onDelete)
                        .font(.subheadline.weight(.medium))
                        .disabled(busy)
                }
            }
        }
    }
}

private struct LostFoundDetailSheet: View {
    let loading: Bool
    let error: String?
    let detail: LostFoundPostDetail?
    let nowSec: Int64
    let imageLoader: LostFoundImageLoader?
    let isOwner: Bool
    let busy: Bool
    let onRetry: () -> Void
    let onCopyContact: (String) -> Void
    let onPreviewImage: (String) -> Void
    let onReport: () -> Void
    let onResolve: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        BusyPanel(title: "正在加载详情…")
                    } else if let error {
                        StatePanel(title: "无法读取详情", detail: error, icon: "exclamationmark.triangle", actionLabel: "重试", action: onRetry)
                    } else if let detail {
                        HStack(spacing: 8) {
                            LostFoundTypePill(text: detail.type.label, tint: detail.type == .found ? .teal : .orange)
                            Text("\(detail.campus.label) · \(detail.category.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(detail.title)
                            .font(.title3.weight(.bold))
                        Text("发布于 \(lostFoundFormatShortTime(detail.createdAt)) · \(lostFoundFormatRemainingDays(expiresAtSec: detail.expiresAt, nowSec: nowSec))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !detail.description.isEmpty {
                            Text(detail.description)
                                .font(.body)
                        }
                        PocketCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(detail.type == .found ? "拾获地点" : "遗失地点")：\(detail.location)")
                                    .font(.subheadline)
                                if !detail.occurredAt.isEmpty {
                                    Text("大致时间：\(detail.occurredAt)")
                                        .font(.subheadline)
                                }
                                if !detail.pickupLocation.isEmpty {
                                    Text("暂存/领取地点：\(detail.pickupLocation)")
                                        .font(.subheadline)
                                }
                                if !detail.contact.isEmpty {
                                    HStack(spacing: 8) {
                                        Text("联系方式：\(detail.contact)")
                                            .font(.subheadline)
                                            .textSelection(.enabled)
                                        Spacer()
                                        Button {
                                            onCopyContact(detail.contact)
                                            copied = true
                                            Task {
                                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                                copied = false
                                            }
                                        } label: {
                                            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                            }
                        }
                        if !detail.images.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(detail.images) { image in
                                        Button {
                                            onPreviewImage(image.fullUrl)
                                        } label: {
                                            LostFoundRemoteImage(
                                                relativePath: image.thumbUrl,
                                                imageLoader: imageLoader,
                                                maxEdgePx: 480,
                                                size: CGSize(width: 112, height: 112)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        HStack(spacing: 10) {
                            if isOwner {
                                Button(detail.type == .found ? "已归还" : "已找回", action: onResolve)
                                    .pocketPrimaryButton()
                                    .disabled(busy)
                                Button("删除", role: .destructive, action: onDelete)
                                    .pocketSecondaryButton(tint: .red)
                                    .disabled(busy)
                            }
                            Spacer()
                            Button {
                                onReport()
                            } label: {
                                Label("举报", systemImage: "flag")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding()
            }
            .navigationTitle("信息详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct LostFoundPublishSheet: View {
    let defaultCampus: LostFoundCampus
    let imagesAllowed: Bool
    let maxImages: Int
    let submitting: Bool
    let errorMessage: String?
    let onClearError: () -> Void
    let onLocalError: (String) -> Void
    let onCancel: () -> Void
    let onSubmit: (LostFoundCreateDraft) -> Void

    @State private var type: LostFoundPostType = .lost
    @State private var campus: LostFoundCampus
    @State private var category: LostFoundCategory = .campusCard
    @State private var title = ""
    @State private var location = ""
    @State private var contact = ""
    @State private var pickupLocation = ""
    @State private var occurredAt = ""
    @State private var description = ""
    @State private var images: [CompressedUploadImage] = []
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var compressing = false

    init(
        defaultCampus: LostFoundCampus,
        imagesAllowed: Bool,
        maxImages: Int,
        submitting: Bool,
        errorMessage: String?,
        onClearError: @escaping () -> Void,
        onLocalError: @escaping (String) -> Void,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (LostFoundCreateDraft) -> Void
    ) {
        self.defaultCampus = defaultCampus
        self.imagesAllowed = imagesAllowed
        self.maxImages = maxImages
        self.submitting = submitting
        self.errorMessage = errorMessage
        self.onClearError = onClearError
        self.onLocalError = onLocalError
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        _campus = State(initialValue: defaultCampus)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("信息类型与分类") {
                    Picker("类型", selection: $type) {
                        Text("寻物启事").tag(LostFoundPostType.lost)
                        Text("失物招领").tag(LostFoundPostType.found)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: type) { _, _ in onClearError() }

                    Picker("校区", selection: $campus) {
                        ForEach(LostFoundCampus.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .onChange(of: campus) { _, _ in onClearError() }

                    Picker("物品分类", selection: $category) {
                        ForEach(LostFoundCategory.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .onChange(of: category) { _, _ in onClearError() }
                }

                Section("基本信息") {
                    TextField("物品简述（必填，2–60 字）", text: $title)
                        .onChange(of: title) { _, next in
                            if next.count > 60 { title = String(next.prefix(60)) }
                            onClearError()
                        }
                    TextField(type == .found ? "拾获地点（必填）" : "遗失地点（必填）", text: $location)
                        .onChange(of: location) { _, next in
                            if next.count > 80 { location = String(next.prefix(80)) }
                            onClearError()
                        }
                    TextField(
                        type == .found ? "联系方式（与领取地点至少填一项）" : "联系方式（必填，如微信/QQ/电话）",
                        text: $contact
                    )
                    .onChange(of: contact) { _, next in
                        if next.count > 80 { contact = String(next.prefix(80)) }
                        onClearError()
                    }
                    if type == .found {
                        TextField("暂存/领取地点（如门卫或服务台）", text: $pickupLocation)
                            .onChange(of: pickupLocation) { _, next in
                                if next.count > 80 { pickupLocation = String(next.prefix(80)) }
                                onClearError()
                            }
                    }
                    TextField("大致时间（选填，如 今天上午 / 12-25）", text: $occurredAt)
                        .onChange(of: occurredAt) { _, next in
                            if next.count > 40 { occurredAt = String(next.prefix(40)) }
                            onClearError()
                        }
                    TextField("补充说明（选填，最多 400 字）", text: $description, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: description) { _, next in
                            if next.count > 400 { description = String(next.prefix(400)) }
                            onClearError()
                        }
                }

                if maxImages > 0 {
                    Section("图片（选填，最多 \(maxImages) 张）") {
                        if imagesAllowed {
                            PhotosPicker(
                                selection: $pickedItems,
                                maxSelectionCount: max(1, maxImages - images.count),
                                matching: .images,
                                photoLibrary: .shared()
                            ) {
                                Label(
                                    compressing ? "压缩处理中…" : "添加图片（\(images.count)/\(maxImages)）",
                                    systemImage: "photo.badge.plus"
                                )
                            }
                            .disabled(compressing || submitting || images.count >= maxImages)
                            .onChange(of: pickedItems) { _, items in
                                guard !items.isEmpty else { return }
                                pickedItems = []
                                processPickedItems(items)
                            }
                        } else {
                            Text("当前仅保留纯文字发布")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if !images.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(images) { image in
                                        LostFoundLocalThumbnail(image: image, enabled: !submitting) {
                                            images.removeAll { $0.id == image.id }
                                            onClearError()
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Text("内容将公开展示并在 \(lostFoundRetentionDays) 天后自动删除。请勿填写身份证、银行卡号、密码等敏感信息；提交图片将自动压缩并移除拍摄位置信息。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("发布失物招领")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                        .disabled(submitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitting ? "提交中…" : "发布") {
                        let draft = LostFoundCreateDraft(
                            type: type,
                            campus: campus,
                            category: category,
                            title: title,
                            description: description,
                            location: location,
                            contact: contact,
                            pickupLocation: pickupLocation,
                            occurredAt: occurredAt,
                            images: images
                        )
                        if let validationError = lostFoundValidateCreateDraft(draft) {
                            onLocalError(validationError)
                        } else {
                            onSubmit(draft)
                        }
                    }
                    .disabled(submitting || compressing)
                }
            }
        }
    }

    private func processPickedItems(_ items: [PhotosPickerItem]) {
        let remaining = max(0, maxImages - images.count)
        let targets = Array(items.prefix(remaining))
        guard !targets.isEmpty else { return }
        onClearError()
        compressing = true
        Task {
            var next: [CompressedUploadImage] = []
            var lastError: String?
            for (offset, item) in targets.enumerated() {
                guard let raw = try? await item.loadTransferable(type: Data.self) else {
                    lastError = "无法读取所选图片，请换一张重试"
                    continue
                }
                switch await LostFoundImageProcessor.compress(data: raw, index: images.count + offset) {
                case .success(let compressed):
                    next.append(compressed)
                case .failure(let error):
                    lastError = error.message
                }
            }
            images = Array((images + next).prefix(maxImages))
            compressing = false
            if let lastError {
                onLocalError(lastError)
            }
        }
    }
}

private struct LostFoundLocalThumbnail: View {
    let image: CompressedUploadImage
    let enabled: Bool
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let uiImage = UIImage(data: image.data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.16))
                    .frame(width: 76, height: 76)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
            }
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white, .black.opacity(0.65))
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .offset(x: 4, y: -4)
            .accessibilityLabel("移除图片")
        }
    }
}

private struct LostFoundReportSheet: View {
    let submitting: Bool
    let errorMessage: String?
    let onClearError: () -> Void
    let onDismiss: () -> Void
    let onSubmit: (LostFoundReportReason, String) -> Void

    @State private var reason: LostFoundReportReason = .spam
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("举报原因") {
                    Picker("原因", selection: $reason) {
                        ForEach(LostFoundReportReason.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .onChange(of: reason) { _, _ in onClearError() }
                    TextField("补充说明（选填，最多 120 字）", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                        .onChange(of: note) { _, next in
                            if next.count > 120 { note = String(next.prefix(120)) }
                            onClearError()
                        }
                }
                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("举报这条信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onDismiss)
                        .disabled(submitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(submitting ? "提交中…" : "提交举报") {
                        onSubmit(reason, note)
                    }
                    .disabled(submitting)
                }
            }
        }
    }
}

private struct LostFoundRemoteImage: View {
    let relativePath: String
    let imageLoader: LostFoundImageLoader?
    let maxEdgePx: Int
    let size: CGSize

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.14)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary.opacity(0.55))
                    }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: "\(relativePath)|\(maxEdgePx)") {
            guard let imageLoader else { return }
            image = await imageLoader.load(relativePath: relativePath, maxEdgePx: maxEdgePx)
        }
    }
}

private struct LostFoundImagePreviewCover: View {
    let relativePath: String
    let imageLoader: LostFoundImageLoader?
    let onDismiss: () -> Void

    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture(perform: onDismiss)
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white, .black.opacity(0.55))
                    .padding(16)
            }
            .accessibilityLabel("关闭预览")
        }
        .task(id: relativePath) {
            guard let imageLoader else { return }
            image = await imageLoader.load(relativePath: relativePath, maxEdgePx: 1440)
        }
    }
}
