import Foundation
import WidgetKit

final class TimetableWidgetStore {
    private static let maxBytes = 2 * 1024 * 1024

    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    var isContainerAvailable: Bool {
        fileURL != nil
    }

    func load() -> TimetableWidgetPayload? {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let fileSize = attributes[.size] as? NSNumber, fileSize.intValue > Self.maxBytes {
                return nil
            }
            let data = try Data(contentsOf: fileURL)
            guard data.count <= Self.maxBytes else { return nil }
            let payload = try JSONDecoder().decode(TimetableWidgetPayload.self, from: data)
            guard payload.schemaVersion == TimetableWidgetPayload.currentSchemaVersion else {
                return nil
            }
            return payload
        } catch {
            return nil
        }
    }

    @discardableResult
    func save(_ payload: TimetableWidgetPayload) -> Bool {
        guard payload.schemaVersion == TimetableWidgetPayload.currentSchemaVersion,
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
            return true
        } catch {
            return false
        }
    }

    static func reloadAllTimetableWidgets() {
        for kind in TimetableWidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        appGroupContainerURL(fileManager: fileManager)?
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("UPCPocketWidget", isDirectory: true)
            .appendingPathComponent("timetable-widget-v1.json")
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
