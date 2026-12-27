import SwiftUI
import UIKit

/// Memory-cached remote image loader for dining catalog photos and review images.
/// Reuses LostFoundImageProcessor for downsampling and EXIF/GPS-stripping JPEG upload compression.
final class DiningImageLoader: @unchecked Sendable {
    private let api: DiningApiClient
    private let cache = NSCache<NSString, UIImage>()

    init(api: DiningApiClient) {
        self.api = api
        cache.countLimit = 80
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func load(relativePath: String, maxEdgePx: Int) async -> UIImage? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = "\(trimmed)#\(maxEdgePx)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let data = await api.fetchImageData(relativePath: trimmed),
              let image = LostFoundImageProcessor.decodeDownsampledThumbnail(from: data, maxEdgePx: maxEdgePx)
        else {
            return nil
        }
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: key, cost: max(1, cost))
        return image
    }

    func compressForUpload(data: Data, index: Int) async -> Result<CompressedUploadImage, LostFoundImageError> {
        await LostFoundImageProcessor.compress(data: data, index: index)
    }
}

struct DiningRemoteImage: View {
    let relativePath: String
    let imageLoader: DiningImageLoader
    let maxEdgePx: Int
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "fork.knife")
                    .font(.title3)
                    .foregroundStyle(.secondary.opacity(0.45))
            }
        }
        .clipped()
        .task(id: "\(relativePath)#\(maxEdgePx)") {
            guard !relativePath.isEmpty else {
                image = nil
                return
            }
            image = await imageLoader.load(relativePath: relativePath, maxEdgePx: maxEdgePx)
        }
    }
}

struct DiningFullscreenImageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let relativePath: String
    let imageLoader: DiningImageLoader

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            DiningRemoteImage(
                relativePath: relativePath,
                imageLoader: imageLoader,
                maxEdgePx: 1440,
                contentMode: .fit
            )
            .ignoresSafeArea()
            .onTapGesture { dismiss() }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(16)
            }
            .accessibilityLabel("关闭预览")
        }
    }
}
