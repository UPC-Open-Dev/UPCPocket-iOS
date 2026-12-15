import XCTest
@testable import UPCPocket

@MainActor
private final class FakePowerStorage: PowerStorage {
    var value: PowerEntry?
    var failure: PocketIssue?
    var buildingsResult: Result<[String], PocketIssue> = .success(["一号楼", "二号楼"])
    var queryResult: Result<PowerQueryResult, PocketIssue> = .failure(.invalidResponse)
    func read() async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        if let value { return .success(value) }
        return .failure(.cacheMissing)
    }
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        let entry = PowerEntry(building: building, room: room, kwh: kwh, recordedAt: Date())
        value = entry
        return .success(entry)
    }
    func clear() async -> Result<Void, PocketIssue> {
        if let failure { return .failure(failure) }
        value = nil; return .success(())
    }
    func fetchBuildings() async -> Result<[String], PocketIssue> { buildingsResult }
    func queryTangdaowan(building _: String, room _: String) async -> Result<PowerQueryResult, PocketIssue> {
        queryResult
    }
}

@MainActor
private final class DelayedPowerStorage: PowerStorage {
    var pending: CheckedContinuation<Result<PowerEntry, PocketIssue>, Never>?
    func read() async -> Result<PowerEntry, PocketIssue> {
        await withCheckedContinuation { pending = $0 }
    }
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        .success(PowerEntry(building: building, room: room, kwh: kwh, recordedAt: Date()))
    }
    func clear() async -> Result<Void, PocketIssue> { .success(()) }
    func fetchBuildings() async -> Result<[String], PocketIssue> { .success([]) }
    func queryTangdaowan(building _: String, room _: String) async -> Result<PowerQueryResult, PocketIssue> {
        .failure(.unexpected)
    }
}

@MainActor
final class PowerTests: XCTestCase {
    private func testDefaults() -> UserDefaults {
        let name = "PowerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testOldRestoreCannotOverwriteClear() async {
        let storage = DelayedPowerStorage()
        let model = PowerModel(storage: storage, defaults: testDefaults())
        let task = Task { await model.restore() }
        while storage.pending == nil { await Task.yield() }
        XCTAssertEqual(model.homeCacheDetail, "读取中…")
        await model.clear()
        storage.pending?.resume(returning: .success(PowerEntry(building: "旧楼", room: "101", kwh: "1", recordedAt: Date())))
        await task.value
        XCTAssertNil(model.entry)
        XCTAssertEqual(model.homeCacheDetail, "尚无本机记录")
    }
    func testOldRestoreCannotOverwriteSave() async {
        let storage = DelayedPowerStorage()
        let model = PowerModel(storage: storage, defaults: testDefaults())
        let task = Task { await model.restore() }
        while storage.pending == nil { await Task.yield() }
        await model.save(building: "新楼", room: "202", kwh: "2")
        storage.pending?.resume(returning: .success(PowerEntry(building: "旧楼", room: "101", kwh: "1", recordedAt: Date())))
        await task.value
        XCTAssertEqual(model.entry?.building, "新楼")
    }
    func testRestoreSaveClearAndFailure() async {
        let storage = FakePowerStorage()
        let model = PowerModel(storage: storage, defaults: testDefaults())
        await model.restore()
        XCTAssertEqual(model.summary, "尚无电量记录")
        XCTAssertEqual(model.homeCacheDetail, "尚无本机记录")
        storage.failure = .storage
        await model.restore()
        XCTAssertEqual(model.homeCacheDetail, "电量缓存读取失败")
        storage.failure = nil
        await model.save(building: "一号楼", room: "101", kwh: "12")
        XCTAssertTrue(model.summary.contains("12 度"))
        storage.failure = .storage
        await model.clear()
        XCTAssertNotNil(model.entry)
        XCTAssertNotNil(model.issue)
        storage.failure = nil
        await model.clear()
        XCTAssertNil(model.entry)
    }

    func testBuildingsQueryCandidatesAndGuzhenkouValidation() async {
        let defaults = testDefaults()
        let storage = FakePowerStorage()
        let model = PowerModel(storage: storage, defaults: defaults)
        await model.loadBuildings()
        XCTAssertEqual(model.buildings, ["一号楼", "二号楼"])

        storage.queryResult = .success(PowerQueryResult(
            reading: nil,
            candidates: [PowerCandidate(systemNo: "s1", building: "一号楼", room: "101A")]
        ))
        await model.query(building: "一号楼", room: "101")
        XCTAssertEqual(model.candidates.count, 1)
        XCTAssertNotNil(model.queryIssue)

        storage.queryResult = .success(PowerQueryResult(
            reading: PowerEntry(building: "一号楼", room: "101A", kwh: "88.50", recordedAt: Date(), isQueried: true),
            candidates: []
        ))
        await model.query(building: "一号楼", room: "101A")
        XCTAssertEqual(model.entry?.kwh, "88.50")
        XCTAssertTrue(model.entry?.isQueried == true)
        XCTAssertTrue(model.candidates.isEmpty)
        XCTAssertEqual(model.lastBuilding, "一号楼")
        XCTAssertEqual(model.lastRoom, "101A")
        XCTAssertTrue(model.summary.contains("校方查询"))

        XCTAssertNil(model.guzhenkouURL(studentId: "2207010101"))
        XCTAssertNil(model.guzhenkouURL(studentId: "bad id!"))
    }

    func testSlotClearHistoryClearAndInvalidBuildingMessage() async {
        let storage = FakePowerStorage()
        let model = PowerModel(storage: storage, defaults: testDefaults())
        await model.save(building: "08号楼(8)", room: "101", kwh: "12.5")
        XCTAssertEqual(model.meters.latest(.room)?.kwh, "12.5")
        XCTAssertEqual(model.meters.series(building: "08号楼(8)", room: "101").count, 1)

        model.clearHistory(building: "08号楼(8)", room: "101")
        XCTAssertTrue(model.meters.series(building: "08号楼(8)", room: "101").isEmpty)
        XCTAssertNotNil(model.meters.latest(.room))

        await model.clearSlot(meter: .room)
        XCTAssertNil(model.entry)
        XCTAssertNil(model.meters.latest(.room))
        XCTAssertEqual(model.lastBuilding, "")
        XCTAssertEqual(model.lastRoom, "")

        storage.queryResult = .failure(.invalidInput)
        await model.query(building: "08", room: "101")
        XCTAssertEqual(model.queryIssue, "上次保存的楼号不在学校当前列表里，请重新选择。")
        model.invalidateQuery()
        XCTAssertNil(model.queryIssue)
        XCTAssertTrue(model.candidates.isEmpty)
    }
}
