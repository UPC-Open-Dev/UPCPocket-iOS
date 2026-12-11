import Foundation
import WidgetKit

enum CompanionWidgetKind {
    static let cardBalance = "com.upcpocket.ios.widget.cardBalance"
    static let power = "com.upcpocket.ios.widget.power"
    static let todo = "com.upcpocket.ios.widget.todo"
    static let all = [cardBalance, power, todo]
}

enum CompanionWidgetDeepLink {
    static let cardBalanceURL = URL(string: "upcpocket://card")!
    static let powerURL = URL(string: "upcpocket://power")!
    static let todoURL = URL(string: "upcpocket://todo")!
    static let todoCreateURL = URL(string: "upcpocket://todo?action=create")!
    static let accountURL = URL(string: "upcpocket://account")!

    static func todoItemURL(id: String) -> URL {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return todoURL }
        var components = URLComponents()
        components.scheme = "upcpocket"
        components.host = "todo"
        components.queryItems = [URLQueryItem(name: "id", value: trimmed)]
        return components.url ?? todoURL
    }
}

enum CardBalanceWidgetStatus: String, Codable, Sendable {
    case ready
    case loading
    case cleaning
    case reconfigure
    case invalidStudentID
    case noAccount
}

/// Identity-free snapshot stored in the App Group container; never store student IDs or credentials.
struct CardBalanceWidgetPayload: VersionedWidgetPayload {
    static let currentSchemaVersion = 1
    static let maxHistorySamples = 7

    let schemaVersion: Int
    let status: CardBalanceWidgetStatus
    let generatedAtEpochMillis: Int64
    let balanceCents: Int64?
    let transitionCents: Int64?
    let totalCents: Int64?
    let balanceText: String?
    let transitionText: String?
    let totalBalanceText: String?
    let fetchedAtEpochMillis: Int64?
    let recentTotalsCents: [Int64]

    func contentEquals(_ other: CardBalanceWidgetPayload?) -> Bool {
        guard let other else { return false }
        return schemaVersion == other.schemaVersion
            && status == other.status
            && balanceCents == other.balanceCents
            && transitionCents == other.transitionCents
            && totalCents == other.totalCents
            && balanceText == other.balanceText
            && transitionText == other.transitionText
            && totalBalanceText == other.totalBalanceText
            && fetchedAtEpochMillis == other.fetchedAtEpochMillis
            && recentTotalsCents == other.recentTotalsCents
    }
}

final class CardBalanceWidgetStore {
    static let filename = "card-balance-widget-v1.json"

    private let storage: WidgetSnapshotFileStore<CardBalanceWidgetPayload>

    init(fileURL: URL? = nil) {
        self.storage = WidgetSnapshotFileStore(filename: Self.filename, fileURL: fileURL)
    }

    var isContainerAvailable: Bool {
        storage.isContainerAvailable
    }

    func load() -> CardBalanceWidgetPayload? {
        storage.load()
    }

    @discardableResult
    func save(_ payload: CardBalanceWidgetPayload) -> Bool {
        storage.save(payload)
    }

    @discardableResult
    func clear() -> Bool {
        storage.clear()
    }

    static func reloadWidgets() {
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionWidgetKind.cardBalance)
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        WidgetContainerPaths.snapshotFileURL(filename: filename, fileManager: fileManager)
    }
}

enum PowerWidgetStatus: String, Codable, Sendable {
    case ready
    case empty
}

struct PowerWidgetPayload: VersionedWidgetPayload {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let status: PowerWidgetStatus
    let generatedAtEpochMillis: Int64
    let building: String?
    let room: String?
    let kwh: String?
    let recordedAtEpochMillis: Int64?
    let isQueried: Bool
    var campusName: String? = nil

    func contentEquals(_ other: PowerWidgetPayload?) -> Bool {
        guard let other else { return false }
        return schemaVersion == other.schemaVersion
            && status == other.status
            && building == other.building
            && room == other.room
            && kwh == other.kwh
            && recordedAtEpochMillis == other.recordedAtEpochMillis
            && isQueried == other.isQueried
            && campusName == other.campusName
    }
}

final class PowerWidgetStore {
    static let filename = "power-widget-v1.json"

    private let storage: WidgetSnapshotFileStore<PowerWidgetPayload>

    init(fileURL: URL? = nil) {
        self.storage = WidgetSnapshotFileStore(filename: Self.filename, fileURL: fileURL)
    }

    var isContainerAvailable: Bool {
        storage.isContainerAvailable
    }

    func load() -> PowerWidgetPayload? {
        storage.load()
    }

    @discardableResult
    func save(_ payload: PowerWidgetPayload) -> Bool {
        storage.save(payload)
    }

    @discardableResult
    func clear() -> Bool {
        storage.clear()
    }

    static func reloadWidgets() {
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionWidgetKind.power)
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        WidgetContainerPaths.snapshotFileURL(filename: filename, fileManager: fileManager)
    }
}

enum TodoWidgetStatus: String, Codable, Sendable {
    case ready
    case readFailed
}

enum TodoWidgetImportance: String, Codable, Sendable {
    case high
    case normal
    case low
}

struct TodoWidgetTask: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let dueAtEpochMillis: Int64?
    let importance: TodoWidgetImportance
}

struct TodoWidgetPayload: VersionedWidgetPayload {
    static let currentSchemaVersion = 1
    static let maxTasks = 12

    let schemaVersion: Int
    let status: TodoWidgetStatus
    let generatedAtEpochMillis: Int64
    let incompleteCount: Int
    let completedCount: Int
    let sortModeRawValue: String
    let tasks: [TodoWidgetTask]

    func contentEquals(_ other: TodoWidgetPayload?) -> Bool {
        guard let other else { return false }
        return schemaVersion == other.schemaVersion
            && status == other.status
            && incompleteCount == other.incompleteCount
            && completedCount == other.completedCount
            && sortModeRawValue == other.sortModeRawValue
            && tasks == other.tasks
    }
}

final class TodoWidgetStore {
    static let filename = "todo-widget-v1.json"

    private let storage: WidgetSnapshotFileStore<TodoWidgetPayload>

    init(fileURL: URL? = nil) {
        self.storage = WidgetSnapshotFileStore(filename: Self.filename, fileURL: fileURL)
    }

    var isContainerAvailable: Bool {
        storage.isContainerAvailable
    }

    func load() -> TodoWidgetPayload? {
        storage.load()
    }

    @discardableResult
    func save(_ payload: TodoWidgetPayload) -> Bool {
        storage.save(payload)
    }

    @discardableResult
    func clear() -> Bool {
        storage.clear()
    }

    static func reloadWidgets() {
        WidgetCenter.shared.reloadTimelines(ofKind: CompanionWidgetKind.todo)
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL? {
        WidgetContainerPaths.snapshotFileURL(filename: filename, fileManager: fileManager)
    }
}
