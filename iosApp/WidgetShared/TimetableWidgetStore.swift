import Foundation
import WidgetKit

final class TimetableWidgetStore {
    static let filename = "timetable-widget-v1.json"
    private let storage: WidgetSnapshotFileStore<TimetableWidgetPayload>

    init(fileURL: URL? = nil) {
        self.storage = WidgetSnapshotFileStore(filename: Self.filename, fileURL: fileURL)
    }

    var isContainerAvailable: Bool {
        storage.isContainerAvailable
    }

    func load() -> TimetableWidgetPayload? {
        storage.load()
    }

    @discardableResult
    func save(_ payload: TimetableWidgetPayload) -> Bool {
        storage.save(payload)
    }

    @discardableResult
    func clear() -> Bool {
        storage.clear()
    }

    static func reloadAllTimetableWidgets() {
        for kind in TimetableWidgetKind.all {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        WidgetContainerPaths.snapshotFileURL(filename: filename, fileManager: fileManager)
    }

    static func appGroupContainerURL(fileManager: FileManager = .default) -> URL? {
        WidgetContainerPaths.appGroupContainerURL(fileManager: fileManager)
    }
}
