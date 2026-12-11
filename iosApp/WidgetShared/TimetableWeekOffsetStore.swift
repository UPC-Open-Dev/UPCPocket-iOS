import AppIntents
import Foundation

enum TimetableWeekShift: String, AppEnum {
    case previous, next, reset

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "课表周方向"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .previous: "上一周", .next: "下一周", .reset: "回到本周"
    ]
}

struct TimetableWeekOffsetStore {
    struct Selection: VersionedWidgetPayload {
        static let currentSchemaVersion = 1
        let schemaVersion: Int
        let anchorWeekStart: String
        let offset: Int

        init(anchorWeekStart: String, offset: Int) {
            self.schemaVersion = Self.currentSchemaVersion
            self.anchorWeekStart = anchorWeekStart
            self.offset = Self.clamped(offset)
        }

        static func clamped(_ offset: Int) -> Int {
            min(2, max(-2, offset))
        }

        func offset(on day: String) -> Int {
            anchorWeekStart == WidgetCampusClock.weekStart(containing: day) ? Self.clamped(offset) : 0
        }
    }

    private let storage: WidgetSnapshotFileStore<Selection>

    init(fileURL: URL? = nil) {
        storage = WidgetSnapshotFileStore(filename: "timetable-week-offset-v1.json", fileURL: fileURL)
    }

    func load() -> Selection? { storage.load() }

    @MainActor
    @discardableResult
    func apply(_ shift: TimetableWeekShift, now: Date) -> Bool {
        let day = WidgetCampusClock.day(now)
        let previous = load()?.offset(on: day) ?? 0
        let offset = switch shift {
        case .previous: previous - 1
        case .next: previous + 1
        case .reset: 0
        }
        return storage.save(Selection(anchorWeekStart: WidgetCampusClock.weekStart(containing: day), offset: offset))
    }
}

struct TimetableWeekShiftIntent: AppIntent {
    static let title: LocalizedStringResource = "切换课表周"
    static let isDiscoverable = false

    @Parameter(title: "方向")
    var shift: TimetableWeekShift

    init() {}

    init(_ shift: TimetableWeekShift) {
        self.shift = shift
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        TimetableWeekOffsetStore().apply(shift, now: .now)
        return .result()
    }
}
