import Foundation

struct DiningCatalogCacheEntry: Codable, Equatable, Sendable {
    let etag: String
    let snapshot: DiningCatalogSnapshot
    let cachedAtMs: Int64
}

private struct DiningFavoritesEnvelope: Codable {
    let stallIds: [String]
}

private enum DiningStorageHelper {
    static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("UPCPocketDining", isDirectory: true)
    }

    static func prepareDirectory(_ url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    static func writeAtomically(_ data: Data, to fileURL: URL) throws {
        try prepareDirectory(fileURL.deletingLastPathComponent())
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var mutable = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }
}

/// Local stall favorites persisted outside backups and completely independent of school CAS accounts.
final class DiningFavoritesStore: Sendable {
    private let fileURL: URL

    init(fileURL: URL = DiningStorageHelper.defaultDirectoryURL().appendingPathComponent("favorites-v1.json")) {
        self.fileURL = fileURL
    }

    func load() -> Set<String> {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(DiningFavoritesEnvelope.self, from: data)
        else {
            return []
        }
        return Set(envelope.stallIds)
    }

    func save(_ stallIds: Set<String>) {
        let trimmed = Array(stallIds.sorted().prefix(200))
        guard let data = try? JSONEncoder().encode(DiningFavoritesEnvelope(stallIds: trimmed)) else { return }
        try? DiningStorageHelper.writeAtomically(data, to: fileURL)
    }
}

/// Offline catalog metadata cache storing ETag + snapshot for weak-network startup.
final class DiningCatalogCacheStore: Sendable {
    private let fileURL: URL

    init(fileURL: URL = DiningStorageHelper.defaultDirectoryURL().appendingPathComponent("catalog-cache-v1.json")) {
        self.fileURL = fileURL
    }

    func load() -> DiningCatalogCacheEntry? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(DiningCatalogCacheEntry.self, from: data)
    }

    func save(_ entry: DiningCatalogCacheEntry) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? DiningStorageHelper.writeAtomically(data, to: fileURL)
    }
}
