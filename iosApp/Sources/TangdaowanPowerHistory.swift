import Foundation
import Observation

struct MeterInput: Equatable, Codable {
    var building: String = ""
    var room: String = ""

    var isEmpty: Bool {
        building.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        room.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum TangdaowanMeter: String, CaseIterable, Identifiable, Codable {
    case room, airConditioner

    var id: Self { self }
    var title: String { self == .room ? "寝室电量" : "空调电量" }

    // Exact pairs documented by the public Android 2.2.2 history tests.
    static let offlinePairBuildings = [
        "04号楼(4)", "04号楼空调(44)", "08号楼(8)", "08号楼空调(48)", "11号楼(11)", "11号楼空调(51)"
    ]

    static func kind(of building: String) -> Self {
        building.contains("空调") ? .airConditioner : .room
    }

    static func displayBuilding(_ building: String) -> String {
        building.replacingOccurrences(of: "[（(][^()（）]*[）)]\\s*$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func pairedBuilding(from source: String, candidates: [String]) -> String? {
        func base(_ name: String) -> String {
            Self.displayBuilding(name).replacingOccurrences(of: "空调", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let name = base(source)
        guard !name.isEmpty else { return nil }
        let matches = candidates.filter { Self.kind(of: $0) == self && base($0) == name }
        return Set(matches).count == 1 ? matches.first : nil
    }
}

// History and latest readings share one atomically updated file. The KMP
// latest-record file remains the existing single-reading compatibility surface.
@MainActor @Observable
final class TangdaowanPowerHistory {
    static let maxEntriesPerSeries = 60

    struct Series: Codable {
        let building: String
        let room: String
        var readings: [PowerEntry]
    }

    private struct State: Codable {
        var room: PowerEntry?
        var airConditioner: PowerEntry?
        var roomInput: MeterInput?
        var airConditionerInput: MeterInput?
        var history: [Series] = []
        var importedLegacy = false
        var knownBuildings: [String]?
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = posixLocale
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()
    private static let queryTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = posixLocale
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    private(set) var issue: String?
    private var state = State()
    private var loaded = false
    private let file: URL?

    static func localFile(_ filename: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketKit", isDirectory: true)
            .appendingPathComponent(filename)
    }

    init(file: URL? = nil) { self.file = file }

    func latest(_ meter: TangdaowanMeter) -> PowerEntry? {
        meter == .room ? state.room : state.airConditioner
    }

    func input(for meter: TangdaowanMeter) -> MeterInput {
        let stored = meter == .room ? state.roomInput : state.airConditionerInput
        if let stored, !stored.isEmpty {
            return stored
        }
        if let reading = latest(meter) {
            return MeterInput(building: reading.building, room: reading.room)
        }
        return MeterInput()
    }

    var newest: PowerEntry? {
        [state.room, state.airConditioner].compactMap { $0 }.max { $0.recordedAt < $1.recordedAt }
    }

    func series(for reading: PowerEntry?) -> [PowerEntry] {
        guard let reading else { return [] }
        return series(building: reading.building, room: reading.room)
    }

    func series(building: String, room: String) -> [PowerEntry] {
        let cleanBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBuilding.isEmpty, !cleanRoom.isEmpty else { return [] }
        return state.history.first {
            $0.building.trimmingCharacters(in: .whitespacesAndNewlines) == cleanBuilding &&
            $0.room.trimmingCharacters(in: .whitespacesAndNewlines) == cleanRoom
        }?.readings ?? []
    }

    func restore(legacy: PowerEntry?) {
        if !loaded {
            loaded = true
            if let file, FileManager.default.fileExists(atPath: file.path) {
                do {
                    state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
                    issue = nil
                } catch {
                    issue = "电量历史读取失败"
                    return
                }
            }
        }
        if !state.importedLegacy {
            if let legacy { record(legacy) }
        } else if let legacy,
                  (latest(TangdaowanMeter.kind(of: legacy.building))?.recordedAt ?? .distantPast) < legacy.recordedAt {
            record(legacy)
        }
    }

    var knownBuildings: [String] { state.knownBuildings ?? [] }

    func rememberBuildings(_ buildings: [String]) {
        guard !buildings.isEmpty else { return }
        if !loaded { restore(legacy: nil) }
        guard buildings != state.knownBuildings else { return }
        var next = state
        next.knownBuildings = buildings
        persist(next)
    }

    func saveInput(building: String, room: String, for meter: TangdaowanMeter) {
        if !loaded { restore(legacy: nil) }
        let cleanBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBuilding = (cleanBuilding.isEmpty || TangdaowanMeter.kind(of: cleanBuilding) == meter) ? cleanBuilding : ""
        let value = MeterInput(building: resolvedBuilding, room: cleanRoom)
        var next = state
        switch meter {
        case .room:
            if next.roomInput == value { return }
            next.roomInput = value
        case .airConditioner:
            if next.airConditionerInput == value { return }
            next.airConditionerInput = value
        }
        next.importedLegacy = true
        persist(next)
    }

    func record(_ value: PowerEntry) {
        if !loaded { restore(legacy: nil) }
        let cleanBuilding = value.building.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = value.room.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = state
        let slotInput = MeterInput(building: cleanBuilding, room: cleanRoom)
        switch TangdaowanMeter.kind(of: cleanBuilding) {
        case .room:
            next.room = value
            next.roomInput = slotInput
        case .airConditioner:
            next.airConditioner = value
            next.airConditionerInput = slotInput
        }
        let readings = Self.merge(series(building: cleanBuilding, room: cleanRoom), with: value)
        next.history.removeAll {
            $0.building.trimmingCharacters(in: .whitespacesAndNewlines) == cleanBuilding &&
            $0.room.trimmingCharacters(in: .whitespacesAndNewlines) == cleanRoom
        }
        next.history.append(Series(building: cleanBuilding, room: cleanRoom, readings: readings))
        next.history = Array(next.history.suffix(20))
        next.importedLegacy = true
        persist(next)
    }

    func clearSlot(_ meter: TangdaowanMeter) {
        if !loaded { restore(legacy: nil) }
        var next = state
        switch meter {
        case .room:
            next.room = nil
            next.roomInput = nil
        case .airConditioner:
            next.airConditioner = nil
            next.airConditionerInput = nil
        }
        next.importedLegacy = true
        persist(next)
    }

    func clearHistory(building: String, room: String) {
        if !loaded { restore(legacy: nil) }
        let cleanBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBuilding.isEmpty, !cleanRoom.isEmpty else { return }
        var next = state
        next.history.removeAll {
            $0.building.trimmingCharacters(in: .whitespacesAndNewlines) == cleanBuilding &&
            $0.room.trimmingCharacters(in: .whitespacesAndNewlines) == cleanRoom
        }
        next.importedLegacy = true
        persist(next)
    }

    func clear(_ meter: TangdaowanMeter?) {
        var next = state
        if meter == nil || meter == .room {
            next.room = nil
            next.roomInput = nil
        }
        if meter == nil || meter == .airConditioner {
            next.airConditioner = nil
            next.airConditionerInput = nil
        }
        next.history.removeAll { meter == nil || TangdaowanMeter.kind(of: $0.building) == meter }
        next.importedLegacy = true
        persist(next)
    }

    static func merge(_ historical: [PowerEntry], with reading: PowerEntry) -> [PowerEntry] {
        var points = historical.sorted { $0.recordedAt < $1.recordedAt }
        if let last = points.last {
            let elapsed = reading.recordedAt.timeIntervalSince(last.recordedAt)
            if elapsed >= 0 && elapsed < 8 * 60 * 60 { points.removeLast() }
            if elapsed < 0 { points.removeAll { $0.recordedAt == reading.recordedAt } }
        }
        points.append(reading)
        return Array(points.sorted { $0.recordedAt < $1.recordedAt }.suffix(maxEntriesPerSeries))
    }

    static func formatShortTime(_ date: Date) -> String {
        shortTimeFormatter.string(from: date)
    }

    static func formatQueryTime(_ date: Date) -> String {
        queryTimeFormatter.string(from: date)
    }

    static func formatKwhDeltaShort(previousKwh: String, currentKwh: String) -> String? {
        guard let prev = parseDecimal(previousKwh), let curr = parseDecimal(currentKwh) else { return nil }
        let diff = roundHalfUpTwoDecimals(curr - prev)
        if diff == .zero { return "无变化" }
        let text = formatTwoDecimalString(diff)
        return diff > .zero ? "+\(text) 度" : "\(text) 度"
    }

    static func formatDeltaSummary(previous: PowerEntry, current: PowerEntry) -> String? {
        guard let prev = parseDecimal(previous.kwh), let curr = parseDecimal(current.kwh) else { return nil }
        let diff = roundHalfUpTwoDecimals(curr - prev)
        let elapsed = max(0, current.recordedAt.timeIntervalSince(previous.recordedAt))
        let interval = formatElapsedCompact(elapsedSeconds: elapsed)
        if diff == .zero {
            return "较上次无变化 · 间隔 \(interval)"
        }
        let text = formatTwoDecimalString(diff)
        if diff > .zero {
            return "较上次 +\(text) 度（电量增加）· 间隔 \(interval)"
        }
        return "较上次 \(text) 度 · 间隔 \(interval)"
    }

    static func formatElapsedCompact(elapsedSeconds: TimeInterval) -> String {
        let totalMinutes = max(1, Int(max(0, elapsedSeconds) / 60))
        if totalMinutes < 60 { return "\(totalMinutes) 分钟" }
        let totalHours = totalMinutes / 60
        if totalHours < 24 { return "\(totalHours) 小时" }
        let days = totalHours / 24
        let remHours = totalHours % 24
        return (days < 3 && remHours > 0) ? "\(days) 天 \(remHours) 小时" : "\(days) 天"
    }

    private static func parseDecimal(_ raw: String) -> Decimal? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.range(of: #"^[-+]?(?:\d+(?:\.\d+)?|\.\d+)$"#, options: .regularExpression) != nil,
              let value = Decimal(string: trimmed, locale: posixLocale),
              !value.isNaN else {
            return nil
        }
        return value
    }

    private static func roundHalfUpTwoDecimals(_ value: Decimal) -> Decimal {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 2, .plain)
        return rounded
    }

    private static func formatTwoDecimalString(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = posixLocale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? NSDecimalNumber(decimal: value).stringValue
    }

    static func write<DataType: Encodable>(_ value: DataType, to file: URL) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var protectedFile = file
        try protectedFile.setResourceValues(values)
    }

    private func persist(_ next: State) {
        state = next
        do {
            if let file { try Self.write(next, to: file) }
            issue = nil
        } catch {
            issue = "电量历史保存失败"
        }
    }
}
