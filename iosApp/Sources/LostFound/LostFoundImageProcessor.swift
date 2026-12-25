import Foundation
import ImageIO
import UIKit

struct LostFoundImageError: Error, Equatable, Sendable {
    let message: String
}

/// Zero-permission image downsampler and EXIF/GPS-stripping JPEG compressor.
/// Matches Android adaptive size targets and Go backend accepted formats (JPEG/PNG/WebP -> JPEG).
enum LostFoundImageProcessor {
    static let primaryMaxEdgePx = 1440
    static let fallbackMaxEdgePx = 1080
    static let targetMaxBytes = 600 * 1024
    static let hardMaxBytes = 1536 * 1024
    private static let jpegQualities: [CGFloat] = [0.82, 0.74, 0.66, 0.58]

    static func computeTargetSize(width: Int, height: Int, maxEdgePx: Int) -> (Int, Int) {
        guard width > 0, height > 0, maxEdgePx > 0 else { return (0, 0) }
        let largest = max(width, height)
        if largest <= maxEdgePx { return (width, height) }
        let scale = Double(maxEdgePx) / Double(largest)
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    static func compress(data: Data, index: Int) async -> Result<CompressedUploadImage, LostFoundImageError> {
        guard !data.isEmpty else {
            return .failure(LostFoundImageError(message: "无法读取所选图片，请换一张重试"))
        }
        return await Task.detached(priority: .userInitiated) {
            guard let first = renderAndEncodeJPEG(data: data, maxEdgePx: primaryMaxEdgePx, index: index) else {
                return .failure(LostFoundImageError(message: "无法读取所选图片，请换一张重试"))
            }
            if first.data.count <= hardMaxBytes {
                return .success(first)
            }
            if let second = renderAndEncodeJPEG(data: data, maxEdgePx: fallbackMaxEdgePx, index: index),
               second.data.count <= hardMaxBytes {
                return .success(second)
            }
            return .failure(LostFoundImageError(message: "图片压缩后仍超出体积限制，请更换图片"))
        }.value
    }

    static func decodeDownsampledThumbnail(from data: Data, maxEdgePx: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxEdgePx),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
    }

    private static func renderAndEncodeJPEG(data: Data, maxEdgePx: Int, index: Int) -> CompressedUploadImage? {
        guard let thumbnail = decodeDownsampledThumbnail(from: data, maxEdgePx: maxEdgePx) else {
            return nil
        }
        let pixelWidth = max(1, Int(thumbnail.size.width.rounded()))
        let pixelHeight = max(1, Int(thumbnail.size.height.rounded()))
        let targetSize = CGSize(width: pixelWidth, height: pixelHeight)

        // Re-drawing onto an opaque white renderer removes alpha and strips all EXIF/GPS metadata.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let sanitized = UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            thumbnail.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        var bestData: Data?
        for quality in jpegQualities {
            guard let candidate = sanitized.jpegData(compressionQuality: quality) else { return nil }
            bestData = candidate
            if candidate.count <= targetMaxBytes {
                break
            }
        }
        guard let finalData = bestData else { return nil }
        return CompressedUploadImage(
            id: UUID().uuidString,
            data: finalData,
            mimeType: "image/jpeg",
            fileName: "item_\(index + 1).jpg",
            width: pixelWidth,
            height: pixelHeight
        )
    }
}
