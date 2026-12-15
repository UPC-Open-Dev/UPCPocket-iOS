import Foundation
import Observation
import UPCPocketKit

struct PowerEntry: Equatable, Codable {
    let building: String
    let room: String
    let kwh: String
    let recordedAt: Date
    let isQueried: Bool

    init(building: String, room: String, kwh: String, recordedAt: Date, isQueried: Bool = false) {
        self.building = building
        self.room = room
        self.kwh = kwh
        self.recordedAt = recordedAt
        self.isQueried = isQueried
    }
}

struct PowerCandidate: Equatable, Identifiable {
    var id: String { "\(systemNo)|\(building)|\(room)" }
    let systemNo: String
    let building: String
    let room: String
}

struct PowerQueryResult: Equatable {
    let reading: PowerEntry?
    let candidates: [PowerCandidate]
}

@MainActor
protocol PowerStorage {
    func read() async -> Result<PowerEntry, PocketIssue>
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue>
    func clear() async -> Result<Void, PocketIssue>
    func fetchBuildings() async -> Result<[String], PocketIssue>
    func queryTangdaowan(building: String, room: String) async -> Result<PowerQueryResult, PocketIssue>
    func guzhenkouURL(studentId: String) -> URL?
}

extension PowerStorage {
    func fetchBuildings() async -> Result<[String], PocketIssue> { .failure(.closedSource) }
    func queryTangdaowan(building _: String, room _: String) async -> Result<PowerQueryResult, PocketIssue> {
        .failure(.closedSource)
    }
    func guzhenkouURL(studentId: String) -> URL? {
        UpcPocket.shared.power.guzhenkouUrl(studentId: studentId).flatMap(URL.init(string:))
    }
}

@MainActor
private struct SharedPowerStorage: PowerStorage {
    func read() async -> Result<PowerEntry, PocketIssue> {
        do { return convert(try await UpcPocket.shared.power.cached()) } catch { return .failure(.unexpected) }
    }
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        do { return convert(try await UpcPocket.shared.power.save(building: building, room: room, kwh: kwh)) }
        catch { return .failure(.unexpected) }
    }
    func clear() async -> Result<Void, PocketIssue> {
        do {
            let result = try await UpcPocket.shared.power.clear()
            if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
            return result.value != nil ? .success(()) : .failure(.invalidResponse)
        } catch { return .failure(.unexpected) }
    }
    func fetchBuildings() async -> Result<[String], PocketIssue> {
        do {
            let result = try await UpcPocket.shared.power.fetchBuildings()
            if let list = result.value as? [String] { return .success(list) }
            if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
            return .failure(.invalidResponse)
        } catch { return .failure(.unexpected) }
    }
    func queryTangdaowan(building: String, room: String) async -> Result<PowerQueryResult, PocketIssue> {
        do {
            let result = try await UpcPocket.shared.power.queryTangdaowan(building: building, room: room)
            if let value = result.value {
                let entry = value.reading.map {
                    PowerEntry(
                        building: $0.building,
                        room: $0.room,
                        kwh: $0.kwh,
                        recordedAt: Date(),
                        isQueried: true
                    )
                }
                let candidates = value.candidates.map {
                    PowerCandidate(systemNo: $0.systemNo, building: $0.building, room: $0.room)
                }
                return .success(PowerQueryResult(reading: entry, candidates: candidates))
            }
            if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
            return .failure(.invalidResponse)
        } catch { return .failure(.unexpected) }
    }
    func guzhenkouURL(studentId: String) -> URL? {
        UpcPocket.shared.power.guzhenkouUrl(studentId: studentId).flatMap(URL.init(string:))
    }
    private func convert(_ result: PocketResult<PowerRecord>) -> Result<PowerEntry, PocketIssue> {
        if let value = result.value {
            return .success(PowerEntry(building: value.building, room: value.room, kwh: value.kwh,
                                       recordedAt: Date(timeIntervalSince1970: Double(value.recordedAtEpochMillis) / 1000),
                                       isQueried: !value.isManual))
        }
        if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
        return .failure(.invalidResponse)
    }
}

@MainActor
@Observable
final class PowerModel {
    private static let lastBuildingKey = "power.lastBuilding"
    private static let lastRoomKey = "power.lastRoom"

    private(set) var entry: PowerEntry?
    let meters: TangdaowanPowerHistory
    private(set) var issue: String?
    private(set) var busy = false
    private(set) var hasRestored = false
    private(set) var readingCache = false
    private(set) var cacheReadFailed = false
    private(set) var estimate: String?
    private(set) var estimateIssue: String?
    private(set) var buildings: [String] = []
    private(set) var buildingsBusy = false
    private(set) var buildingsIssue: String?
    private(set) var queryBusy = false
    private(set) var queryIssue: String?
    private(set) var candidates: [PowerCandidate] = []
    private(set) var lastBuilding: String
    private(set) var lastRoom: String
    @ObservationIgnored private let storage: any PowerStorage
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let diagnostics: DiagnosticSettingsModel?
    @ObservationIgnored private var generation = UUID()

    init(defaults: UserDefaults = .standard, diagnostics: DiagnosticSettingsModel? = nil) {
        self.storage = SharedPowerStorage()
        self.meters = TangdaowanPowerHistory(file: TangdaowanPowerHistory.localFile("tangdaowan-power-history-v1.json"))
        self.defaults = defaults
        self.diagnostics = diagnostics
        self.lastBuilding = defaults.string(forKey: Self.lastBuildingKey) ?? ""
        self.lastRoom = defaults.string(forKey: Self.lastRoomKey) ?? ""
    }

    init(storage: any PowerStorage, defaults: UserDefaults = .standard, diagnostics: DiagnosticSettingsModel? = nil) {
        self.storage = storage
        self.meters = TangdaowanPowerHistory()
        self.defaults = defaults
        self.diagnostics = diagnostics
        self.lastBuilding = defaults.string(forKey: Self.lastBuildingKey) ?? ""
        self.lastRoom = defaults.string(forKey: Self.lastRoomKey) ?? ""
    }

    var summary: String {
        entry.map { "\($0.building) \($0.room) · \($0.kwh) 度（\($0.isQueried ? "校方查询" : "手工记录")）" } ?? "尚无电量记录"
    }

    var homeCacheDetail: String {
        if let entry { return entry.isQueried ? "校方实时查询" : "本机手工记录" }
        if readingCache && !hasRestored { return "读取中…" }
        return cacheReadFailed ? "电量缓存读取失败" : "尚无本机记录"
    }

    func entry(for campus: CampusChoice) -> PowerEntry? {
        campus == .tangdaowan ? entry : nil
    }

    func restore() async {
        guard !busy, !queryBusy, !readingCache else { return }
        let id = generation
        readingCache = true
        defer { readingCache = false }
        let result = await storage.read()
        guard id == generation, !busy, !queryBusy else { return }
        cacheReadFailed = false
        switch result {
        case .success(let value):
            meters.restore(legacy: value)
            entry = meters.newest ?? value
            issue = nil
            if lastBuilding.isEmpty && lastRoom.isEmpty {
                saveSelection(building: value.building, room: value.room)
            }
        case .failure(.cacheMissing):
            meters.restore(legacy: nil)
            entry = meters.newest
            issue = nil
        case .failure(let error):
            cacheReadFailed = true
            issue = error.detail
        }
        hasRestored = true
    }

    func refreshHomeIfStale(account _: SchoolAccountModel) async {}

    func loadBuildings(force: Bool = false) async {
        guard !buildingsBusy else { return }
        if !force && !buildings.isEmpty { return }
        buildingsBusy = true
        buildingsIssue = nil
        let result = await storage.fetchBuildings()
        buildingsBusy = false
        switch result {
        case .success(let list):
            buildings = list
            buildingsIssue = list.isEmpty ? "学校页面暂未返回可用楼栋。" : nil
        case .failure(let error):
            buildingsIssue = error.detail
        }
    }

    func query(building: String, room: String) async {
        guard !busy, !queryBusy else { return }
        let cleanBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBuilding.isEmpty, !cleanRoom.isEmpty else {
            queryIssue = "请选择楼栋并填写房间号。"
            return
        }
        let id = UUID()
        generation = id
        queryBusy = true
        queryIssue = nil
        candidates = []
        let result = await storage.queryTangdaowan(building: cleanBuilding, room: cleanRoom)
        guard id == generation else { return }
        queryBusy = false
        switch result {
        case .success(let output):
            if let reading = output.reading {
                meters.record(reading)
                entry = reading
                candidates = []
                queryIssue = nil
                issue = nil
                saveSelection(building: reading.building, room: reading.room)
                cacheReadFailed = false
                hasRestored = true
                diagnostics?.record(module: .power, action: .queryComplete, result: .ok)
            } else if !output.candidates.isEmpty {
                candidates = output.candidates
                queryIssue = "匹配到多个房间，请选择具体房间继续查询。"
                diagnostics?.record(module: .power, action: .queryComplete, result: .partial, itemCount: output.candidates.count)
            } else {
                queryIssue = "未查到该房间电量记录，请核对楼栋与房间号。"
                diagnostics?.record(module: .power, action: .queryComplete, result: .ok, reason: .empty)
            }
        case .failure(let error):
            queryIssue = error == .invalidInput ? "上次保存的楼号不在学校当前列表里，请重新选择。" : error.detail
            diagnostics?.record(
                module: .power,
                action: .queryFail,
                result: error == .timeout ? .timeout : .fail,
                reason: DiagnosticReason(issue: error)
            )
        }
    }

    func invalidateQuery() {
        generation = UUID()
        queryBusy = false
        candidates = []
        queryIssue = nil
    }

    func guzhenkouURL(studentId: String) -> URL? {
        storage.guzhenkouURL(studentId: studentId)
    }

    func save(building: String, room: String, kwh: String) async {
        guard !busy, !queryBusy else { return }
        generation = UUID()
        busy = true
        let result = await storage.save(building: building, room: room, kwh: kwh)
        busy = false
        switch result {
        case .success(let value):
            meters.record(value)
            entry = value
            issue = nil
            queryIssue = nil
            candidates = []
            saveSelection(building: value.building, room: value.room)
            cacheReadFailed = false
            hasRestored = true
        case .failure(let error): issue = error == .invalidInput ? "请填写楼号、房间号和有效电量（最多三位小数）。" : error.detail
        }
    }
    func calculate(amount: String, price: String) {
        let result = UpcPocket.shared.power.estimate(amount: amount, unitPrice: price)
        if let value = result.value {
            estimate = value as String
            estimateIssue = nil
        } else {
            estimate = nil
            estimateIssue = "请填写有效金额和大于零的单价；金额最多两位、单价最多四位小数。"
        }
    }
    func clearEstimate() { estimate = nil; estimateIssue = nil }
    func clearSlot(meter: TangdaowanMeter) async {
        guard !busy, !queryBusy else { return }
        generation = UUID()
        busy = true
        let clearsLatest = entry.map { TangdaowanMeter.kind(of: $0.building) } == meter
        let result: Result<Void, PocketIssue> = clearsLatest ? await storage.clear() : .success(())
        busy = false
        switch result {
        case .success:
            meters.clearSlot(meter)
            entry = meters.newest
            issue = nil
            candidates = []
            queryIssue = nil
            cacheReadFailed = false
            hasRestored = true
            if let entry {
                saveSelection(building: entry.building, room: entry.room)
            } else {
                saveSelection(building: "", room: "")
            }
        case .failure(let error):
            issue = error.detail
        }
    }
    func clearHistory(building: String, room: String) {
        guard !busy, !queryBusy else { return }
        meters.clearHistory(building: building, room: room)
    }
    func clear(meter: TangdaowanMeter? = nil) async {
        guard !busy, !queryBusy else { return }
        generation = UUID()
        busy = true
        let clearsLatest = meter == nil || entry.map { TangdaowanMeter.kind(of: $0.building) } == meter
        let result: Result<Void, PocketIssue> = clearsLatest ? await storage.clear() : .success(())
        busy = false
        switch result {
        case .success:
            meters.clear(meter)
            entry = meters.newest
            issue = nil
            candidates = []
            queryIssue = nil
            cacheReadFailed = false
            hasRestored = true
        case .failure(let error): issue = error.detail
        }
    }

    private func saveSelection(building: String, room: String) {
        lastBuilding = building
        lastRoom = room
        defaults.set(building, forKey: Self.lastBuildingKey)
        defaults.set(room, forKey: Self.lastRoomKey)
    }
}
