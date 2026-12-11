import Foundation
import Observation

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
    struct Series: Codable {
        let building: String
        let room: String
        var readings: [PowerEntry]
    }

    private struct State: Codable {
        var room: PowerEntry?
        var airConditioner: PowerEntry?
        var history: [Series] = []
        var importedLegacy = false
        var knownBuildings: [String]?
    }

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

    var newest: PowerEntry? {
        [state.room, state.airConditioner].compactMap { $0 }.max { $0.recordedAt < $1.recordedAt }
    }

    func series(for reading: PowerEntry?) -> [PowerEntry] {
        guard let reading else { return [] }
        return state.history.first { $0.building == reading.building && $0.room == reading.room }?.readings ?? []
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

    func record(_ value: PowerEntry) {
        if !loaded { restore(legacy: nil) }
        var next = state
        switch TangdaowanMeter.kind(of: value.building) {
        case .room: next.room = value
        case .airConditioner: next.airConditioner = value
        }
        let readings = Self.merge(series(for: value), with: value)
        next.history.removeAll { $0.building == value.building && $0.room == value.room }
        next.history.append(Series(building: value.building, room: value.room, readings: readings))
        next.history = Array(next.history.suffix(20))
        next.importedLegacy = true
        persist(next)
    }

    func clear(_ meter: TangdaowanMeter?) {
        var next = state
        if meter == nil || meter == .room { next.room = nil }
        if meter == nil || meter == .airConditioner { next.airConditioner = nil }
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
        return Array(points.sorted { $0.recordedAt < $1.recordedAt }.suffix(60))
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
