import PhotosUI
import SwiftUI
import UIKit

struct DiningReviewComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let stall: DiningStall
    let editingReview: DiningReview?
    let model: DiningModel
    let onSubmitted: () -> Void

    @State private var taste = 5
    @State private var valueScore = 5
    @State private var speed = 5
    @State private var content = ""
    @State private var spentText = ""
    @State private var recommendedDish = ""
    @State private var keepImages: [DiningReviewImage] = []
    @State private var newImages: [CompressedUploadImage] = []
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var errorMsg: String?

    private var maxImages: Int { model.meta.maxImages }
    private var remainingSlots: Int { max(0, maxImages - keepImages.count - newImages.count) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    starRow("口味口碑", score: $taste)
                    starRow("性价比", score: $valueScore)
                    starRow("出餐速度", score: $speed)

                    TextEditor(text: $content)
                        .frame(minHeight: 110)
                        .padding(8)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(alignment: .topLeading) {
                            if content.isEmpty {
                                Text("分享真实体验（5–500 字）")
                                    .foregroundStyle(.tertiary)
                                    .padding(14)
                                    .allowsHitTesting(false)
                            }
                        }
                        .onChange(of: content) { _, next in
                            if next.count > 500 { content = String(next.prefix(500)) }
                            errorMsg = nil
                        }

                    HStack(spacing: 8) {
                        TextField("人均 ¥（选填）", text: $spentText)
                            .keyboardType(.decimalPad)
                            .padding(10)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            .onChange(of: spentText) { _, _ in errorMsg = nil }
                        TextField("推荐菜（选填）", text: $recommendedDish)
                            .padding(10)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            .onChange(of: recommendedDish) { _, next in
                                if next.count > 40 { recommendedDish = String(next.prefix(40)) }
                                errorMsg = nil
                            }
                    }

                    if model.meta.imagesAllowed && maxImages > 0 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("实拍图片（选填，最多 \(maxImages) 张，自动去 EXIF）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(keepImages) { img in
                                        ZStack(alignment: .topTrailing) {
                                            DiningRemoteImage(
                                                relativePath: img.thumbUrl,
                                                imageLoader: model.imageLoader,
                                                maxEdgePx: 256
                                            )
                                            .frame(width: 76, height: 76)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            removeButton { keepImages.removeAll { $0.id == img.id } }
                                        }
                                    }
                                    ForEach(newImages, id: \.id) { img in
                                        ZStack(alignment: .topTrailing) {
                                            if let uiImage = UIImage(data: img.data) {
                                                Image(uiImage: uiImage)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 76, height: 76)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                            }
                                            removeButton { newImages.removeAll { $0.id == img.id } }
                                        }
                                    }
                                    if remainingSlots > 0 {
                                        PhotosPicker(
                                            selection: $selectedPhotos,
                                            maxSelectionCount: remainingSlots,
                                            matching: .images
                                        ) {
                                            VStack(spacing: 4) {
                                                Image(systemName: "photo.badge.plus")
                                                    .font(.title3)
                                                Text("加图").font(.caption2)
                                            }
                                            .frame(width: 76, height: 76)
                                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let errorMsg {
                        Text(errorMsg).font(.footnote).foregroundStyle(.red)
                    }

                    Text("评价将公开展示，请勿包含个人隐私或敏感信息。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(editingReview == nil ? "发布评价" : "保存修改")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(busy)
                }
                .padding(20)
            }
            .navigationTitle(editingReview == nil ? "评价 · \(stall.shortName)" : "编辑评价 · \(stall.shortName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(busy)
                }
            }
            .onAppear {
                if let rev = editingReview {
                    taste = rev.tasteScore
                    valueScore = rev.valueScore
                    speed = rev.speedScore
                    content = rev.content
                    spentText = rev.spentYuan.map { String($0) } ?? ""
                    recommendedDish = rev.recommendedDish
                    keepImages = rev.images
                }
            }
            .onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    await importPhotos(items)
                    selectedPhotos = []
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func starRow(_ label: String, score: Binding<Int>) -> some View {
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        return HStack {
            Text(label).font(.subheadline.weight(.medium))
            Spacer()
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { index in
                    Button {
                        score.wrappedValue = index
                    } label: {
                        Image(systemName: index <= score.wrappedValue ? "star.fill" : "star")
                            .font(.title3)
                            .foregroundStyle(index <= score.wrappedValue ? gold : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label) \(index) 星")
                }
            }
        }
    }

    private func removeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.white)
                .background(Color.black.opacity(0.6), in: Circle())
        }
        .padding(4)
        .accessibilityLabel("移除图片")
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        for (offset, item) in items.prefix(remainingSlots).enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                errorMsg = "无法读取所选图片，请换一张重试"
                continue
            }
            switch await model.imageLoader.compressForUpload(data: data, index: newImages.count + offset) {
            case .success(let compressed):
                newImages.append(compressed)
            case .failure(let error):
                errorMsg = error.message
            }
        }
    }

    private func submit() {
        let draft = DiningReviewDraft(
            tasteScore: taste,
            valueScore: valueScore,
            speedScore: speed,
            content: content,
            spentYuanText: spentText,
            recommendedDish: recommendedDish,
            keepImageIds: keepImages.map(\.id)
        )
        let check = validateDiningReviewDraft(draft, maxImages: maxImages, newImageCount: newImages.count)
        if let err = check.error {
            errorMsg = err
            return
        }
        busy = true
        errorMsg = nil
        Task {
            defer { busy = false }
            switch await model.submitReview(
                stallId: stall.id,
                editingReviewId: editingReview?.id,
                draft: draft,
                images: newImages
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

struct DiningAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let user: CommunityUser
    let model: DiningModel
    let onOpenStall: (String) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CommunityAccountProfileSection(
                        user: user,
                        auth: model.communityAuth,
                        onSignedOut: {
                            Task { await model.onSignedOutOrDeleted() }
                            dismiss()
                        },
                        onAccountDeleted: {
                            Task { await model.onSignedOutOrDeleted() }
                            dismiss()
                        }
                    )

                    Divider()
                    Text("历史评价").font(.headline)
                    if model.myReviewsLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if model.myReviews.isEmpty {
                        Text("还没有发表过食堂评价。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.myReviews) { review in
                            PocketCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(review.stallName.isEmpty ? review.stallId : review.stallName)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(diningReviewStatusLabel(review.status))
                                            .font(.caption)
                                            .foregroundStyle(.tint)
                                    }
                                    Text(review.content)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .onTapGesture {
                                dismiss()
                                onOpenStall(review.stallId)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("我的食堂评价")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await model.loadMyReviews()
            }
        }
    }
}
