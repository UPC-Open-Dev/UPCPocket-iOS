import Foundation

extension Notification.Name {
    static let widgetSnapshotsChanged = Self("UPCPocket.widgetSnapshotsChanged")
}

enum WidgetContainerPaths {
    static let widgetDirectoryName = "UPCPocketWidget"

    static func snapshotFileURL(filename: String, fileManager: FileManager = .default) -> URL? {
        appGroupContainerURL(fileManager: fileManager)?
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(widgetDirectoryName, isDirectory: true)
            .appendingPathComponent(filename)
    }

    static func appGroupContainerURL(fileManager: FileManager = .default) -> URL? {
        var candidates: [String] = []
        if let configured = Bundle.main.object(forInfoDictionaryKey: "UPCPocketAppGroupIdentifier") as? String,
           !configured.isEmpty {
            candidates.append(configured)
        }
        if let bundleID = Bundle.main.bundleIdentifier {
            let hostID = bundleID.hasSuffix(".widgets")
                ? String(bundleID.dropLast(".widgets".count))
                : bundleID
            candidates.append("group.\(hostID)")
        }
        candidates.append("group.com.upcpocket.ios")

        var seen = Set<String>()
        for groupID in candidates where seen.insert(groupID).inserted {
            if let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                return container
            }
        }
        return nil
    }
}

protocol VersionedWidgetPayload: Codable, Equatable, Sendable {
    static var currentSchemaVersion: Int { get }
    var schemaVersion: Int { get }
}

enum WidgetSnapshotRead<Payload> {
    case unavailable, missing, unreadable, available(Payload)
}

final class WidgetSnapshotFileStore<Payload: VersionedWidgetPayload> {
    static var maxBytes: Int { 2 * 1024 * 1024 }

    private let fileURL: URL?

    init(filename: String, fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileURL = fileURL ?? WidgetContainerPaths.snapshotFileURL(filename: filename, fileManager: fileManager)
    }

    init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    var isContainerAvailable: Bool {
        fileURL != nil
    }

    func load() -> Payload? {
        guard case .available(let payload) = inspect() else { return nil }
        return payload
    }

    func inspect() -> WidgetSnapshotRead<Payload> {
        guard let fileURL else { return .unavailable }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let fileSize = attributes[.size] as? NSNumber, fileSize.intValue > Self.maxBytes {
                return .unreadable
            }
            let data = try Data(contentsOf: fileURL)
            guard data.count <= Self.maxBytes else { return .unreadable }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            guard payload.schemaVersion == Payload.currentSchemaVersion else {
                return .unreadable
            }
            return .available(payload)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return .missing
        } catch {
            return .unreadable
        }
    }

    @discardableResult
    func save(_ payload: Payload) -> Bool {
        guard payload.schemaVersion == Payload.currentSchemaVersion,
              let fileURL else {
            return false
        }
        do {
            let encoded = try JSONEncoder().encode(payload)
            guard encoded.count <= Self.maxBytes else { return false }

            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var dirURL = directory
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            try? dirURL.setResourceValues(dirValues)

            try encoded.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var targetURL = fileURL
            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            try? targetURL.setResourceValues(fileValues)
            NotificationCenter.default.post(name: .widgetSnapshotsChanged, object: nil)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func clear() -> Bool {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return true
        }
        do {
            try FileManager.default.removeItem(at: fileURL)
            NotificationCenter.default.post(name: .widgetSnapshotsChanged, object: nil)
            return true
        } catch {
            return false
        }
    }
}
