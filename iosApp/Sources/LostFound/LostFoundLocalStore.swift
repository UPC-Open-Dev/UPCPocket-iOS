import Foundation

private struct LostFoundMyPostsEnvelope: Codable {
    let version: Int
    let items: [LostFoundMyPostRecord]

    private enum CodingKeys: String, CodingKey {
        case version, items
    }

    init(version: Int = 1, items: [LostFoundMyPostRecord]) {
        self.version = version
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        items = try c.decodeIfPresent([LostFoundMyPostRecord].self, forKey: .items) ?? []
    }
}

/// Stores anonymous `manageToken` records privately in `Application Support/lost-found/my-posts-v1.json`.
/// Excluded from backups and completely independent from school accounts.
actor LostFoundLocalStore {
    let fileURL: URL
    private let maxRecords: Int

    init(fileURL: URL? = nil, maxRecords: Int = 50) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.maxRecords = maxRecords
    }

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("lost-found", isDirectory: true)
            .appendingPathComponent("my-posts-v1.json", isDirectory: false)
    }

    func loadActive(nowSec: Int64) -> [LostFoundMyPostRecord] {
        let all = readAll()
        let active = all
            .filter { $0.expiresAt > nowSec }
            .sorted { $0.createdAt > $1.createdAt }
        if active.count != all.count {
            writeAll(active)
        }
        return active
    }

    func saveNew(_ record: LostFoundMyPostRecord, nowSec: Int64) -> [LostFoundMyPostRecord] {
        let active = readAll().filter { $0.expiresAt > nowSec && $0.id != record.id }
        let next = ([record] + active)
            .sorted { $0.createdAt > $1.createdAt }
        let capped = Array(next.prefix(maxRecords))
        writeAll(capped)
        return capped
    }

    func syncStatuses(_ updates: [LostFoundMyPostStatusItem], nowSec: Int64) -> [LostFoundMyPostRecord] {
        var map = [String: LostFoundMyPostStatusItem]()
        map.reserveCapacity(updates.count)
        for item in updates {
            map[item.id] = item
        }
        let current = readAll().filter { $0.expiresAt > nowSec }
        let merged = current.compactMap { record -> LostFoundMyPostRecord? in
            guard let update = map[record.id] else { return record }
            if update.status == .expired { return nil }
            var copy = record
            copy.status = update.status
            if update.expiresAt > 0 { copy.expiresAt = update.expiresAt }
            copy.reportCount = update.reportCount
            return copy
        }.sorted { $0.createdAt > $1.createdAt }
        writeAll(merged)
        return merged
    }

    func markResolved(postId: String, nowSec: Int64) -> [LostFoundMyPostRecord] {
        let next = readAll()
            .filter { $0.expiresAt > nowSec }
            .map { record -> LostFoundMyPostRecord in
                guard record.id == postId else { return record }
                var copy = record
                copy.status = .resolved
                return copy
            }
        writeAll(next)
        return next
    }

    func remove(postId: String, nowSec: Int64) -> [LostFoundMyPostRecord] {
        let next = readAll().filter { $0.expiresAt > nowSec && $0.id != postId }
        writeAll(next)
        return next
    }

    private func readAll() -> [LostFoundMyPostRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(LostFoundMyPostsEnvelope.self, from: data)
        else {
            return []
        }
        return envelope.items
    }

    private func writeAll(_ items: [LostFoundMyPostRecord]) {
        let fm = FileManager.default
        let parent = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            var mutableParent = parent
            try? mutableParent.setResourceValues(dirValues)

            let encoded = try JSONEncoder().encode(LostFoundMyPostsEnvelope(version: 1, items: items))
            try encoded.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            var mutableFile = fileURL
            try? mutableFile.setResourceValues(fileValues)
        } catch {
            // Keep prior file intact when write fails.
        }
    }
}
