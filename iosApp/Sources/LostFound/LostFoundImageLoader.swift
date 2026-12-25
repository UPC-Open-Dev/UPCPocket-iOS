import CryptoKit
import Foundation
import UIKit

/// Bounded image loader backed by NSCache (16 MiB) and a private disk cache (32 MiB, 7-day TTL).
/// Strictly fetches relative `/api/v1/images/...` paths through LostFoundApiClient.
actor LostFoundImageLoader {
    static let maxMemoryBytes = 16 * 1024 * 1024
    static let maxDiskBytes: Int64 = 32 * 1024 * 1024
    static let maxSingleDownloadBytes = 4 * 1024 * 1024
    static let maxAgeSeconds: TimeInterval = 7 * 24 * 3600

    private let cacheDirectory: URL
    private let apiClient: LostFoundApiClient
    private let memoryCache: NSCache<NSString, UIImage>
    private let now: @Sendable () -> Date

    init(
        apiClient: LostFoundApiClient,
        cacheDirectory: URL? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.apiClient = apiClient
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory()
        self.now = now
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = Self.maxMemoryBytes
        memoryCache = cache
    }

    static func defaultCacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("lost-found-images", isDirectory: true)
    }

    func load(relativePath: String, maxEdgePx: Int) async -> UIImage? {
        guard let resolvedURL = apiClient.resolveImageUrl(relativePath) else { return nil }
        let fileKey = Self.sha256Hex(resolvedURL.absoluteString)
        let memoryKey = "\(fileKey)_\(maxEdgePx)" as NSString
        if let cached = memoryCache.object(forKey: memoryKey) {
            return cached
        }

        let targetFile = cacheDirectory.appendingPathComponent(fileKey, isDirectory: false)
        let rawData: Data
        if let diskData = readDiskIfFresh(fileURL: targetFile) {
            rawData = diskData
        } else if let downloaded = await apiClient.fetchImageData(
            relativePath: relativePath,
            maxBytes: Self.maxSingleDownloadBytes
        ) {
            writeDiskAndPrune(data: downloaded, targetFile: targetFile)
            rawData = downloaded
        } else {
            return nil
        }

        guard let image = LostFoundImageProcessor.decodeDownsampledThumbnail(from: rawData, maxEdgePx: maxEdgePx) else {
            return nil
        }
        let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        memoryCache.setObject(image, forKey: memoryKey, cost: max(1, cost))
        return image
    }

    private func readDiskIfFresh(fileURL: URL) -> Data? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path),
              let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let modified = attrs[.modificationDate] as? Date
        else {
            return nil
        }
        if now().timeIntervalSince(modified) > Self.maxAgeSeconds {
            try? fm.removeItem(at: fileURL)
            return nil
        }
        return try? Data(contentsOf: fileURL)
    }

    private func writeDiskAndPrune(data: Data, targetFile: URL) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try data.write(to: targetFile, options: [.atomic])
            pruneDisk()
        } catch {
            // Non-fatal cache write failure.
        }
    }

    private func pruneDisk() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let currentNow = now()
        var valid: [(url: URL, modified: Date, size: Int64)] = []
        var totalBytes: Int64 = 0
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true
            else {
                continue
            }
            let modified = values.contentModificationDate ?? .distantPast
            let size = Int64(values.fileSize ?? 0)
            if url.pathExtension == "tmp" || currentNow.timeIntervalSince(modified) > Self.maxAgeSeconds {
                try? fm.removeItem(at: url)
            } else {
                valid.append((url, modified, size))
                totalBytes += size
            }
        }
        guard totalBytes > Self.maxDiskBytes else { return }
        for entry in valid.sorted(by: { $0.modified < $1.modified }) {
            if (try? fm.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.size
                if totalBytes <= Self.maxDiskBytes { break }
            }
        }
    }

    private static func sha256Hex(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
