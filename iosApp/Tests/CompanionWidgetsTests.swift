import Foundation
import XCTest
@testable import UPCPocket

@MainActor
private final class WidgetCardTestVault: SchoolAccountVault {
    var record: SchoolAccountRecord?

    init(username: String = "2207010101", version: String = "v1") {
        record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: username, password: "pw"),
            version: version
        )
    }

    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor
private final class WidgetCardTestService: CardBalanceService {
    var validStudentId = true
    var cachedResult: Result<CardBalancePayload, PocketIssue> = .failure(.cacheMissing)
    var refreshResult: Result<CardBalancePayload, PocketIssue> = .failure(.network)

    func isValidStudentId(_ value: String) -> Bool { validStudentId && value.count >= 6 }

    func cached(accountVersion _: String, studentId _: String) async -> Result<CardBalancePayload, PocketIssue> {
        cachedResult
    }

    func refresh(
        accountVersion _: String,
        studentId _: String,
        authorization _: SchoolAccountAuthorizationToken
    ) async -> Result<CardBalancePayload, PocketIssue> {
        refreshResult
    }

    func clear() async -> Result<Void, PocketIssue> { .success(()) }
}

@MainActor
private final class WidgetPowerTestStorage: PowerStorage {
    var value: PowerEntry?
    var failure: PocketIssue?

    func read() async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        if let value { return .success(value) }
        return .failure(.cacheMissing)
    }

    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue> {
        if let failure { return .failure(failure) }
        let entry = PowerEntry(building: building, room: room, kwh: kwh, recordedAt: Date(), isQueried: false)
        value = entry
        return .success(entry)
    }

    func clear() async -> Result<Void, PocketIssue> {
        if let failure { return .failure(failure) }
        value = nil
        return .success(())
    }
}

@MainActor
final class CompanionWidgetsTests: XCTestCase {
    private func testDefaults() -> UserDefaults {
        let suite = "CompanionWidgetsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testWidgetGuideListsAllFamiliesUsedByTheExtension() {
        XCTAssertEqual(PocketWidget.allCases.map(\.title),
                       ["今日课表", "今明课表", "本周课表", "校园卡余额", "宿舍电量", "待办清单"])
        XCTAssertEqual(PocketWidget.allCases.map(\.sizeLabel), [
            "桌面 小、中 · 锁屏 矩形、行内",
            "桌面 中、大",
            "桌面 大、超大（iPad）",
            "桌面 小、中 · 锁屏 矩形、行内",
            "桌面 小、中 · 锁屏 矩形、行内",
            "桌面 小、中、大 · 锁屏 矩形",
        ])
    }

    func testSettingsSnapshotStatusAndImmediateSyncRepairAnUnreadableFile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-settings-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(TodoWidgetStore.filename)
        let source = WidgetSnapshotSource.todo
        XCTAssertEqual(source.inspect { _ in nil }, .unavailable)
        XCTAssertEqual(source.inspect { _ in url }, .missing)

        let planner = LocalPlanner(defaults: testDefaults())
        var reloads = 0
        let bridge = TodoWidgetBridge(fileURL: url, reloadWidgets: { reloads += 1 })
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let initial = await bridge.sync(planner: planner, now: first)
        XCTAssertEqual(initial, .written)
        XCTAssertEqual(source.inspect { _ in url }, .written(at: first, detail: "暂无未完成待办"))
        let noChange = await bridge.sync(planner: planner, now: first.addingTimeInterval(60))
        XCTAssertEqual(noChange, .unchanged)
        XCTAssertEqual(reloads, 1)

        try Data("invalid".utf8).write(to: url)
        XCTAssertEqual(source.inspect { _ in url }, .unreadable)
        let second = first.addingTimeInterval(120)
        let repaired = await bridge.sync(planner: planner, now: second, force: true)
        XCTAssertEqual(repaired, .written)
        XCTAssertEqual(source.inspect { _ in url }, .written(at: second, detail: "暂无未完成待办"))
        XCTAssertEqual(reloads, 2)

        let inaccessible = TodoWidgetBridge(fileURL: url.appendingPathComponent("invalid-child"),
                                            reloadWidgets: { reloads += 1 })
        let failed = await inaccessible.sync(planner: planner, force: true)
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(reloads, 2)
    }

    func testCompanionStoresRoundTripValidateSchemaSizeAndReadOnlyClear() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("companion-widgets-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }

        let cardURL = dir.appendingPathComponent(CardBalanceWidgetStore.filename)
        let cardStore = CardBalanceWidgetStore(fileURL: cardURL)
        XCTAssertNil(cardStore.load())
        let cardPayload = CardBalanceWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: 1000,
            balanceCents: 10000,
            transitionCents: 2000,
            totalCents: 12000,
            balanceText: "100.00",
            transitionText: "20.00",
            totalBalanceText: "120.00",
            fetchedAtEpochMillis: 2000,
            recentTotalsCents: [14000, 12000]
        )
        XCTAssertTrue(cardStore.save(cardPayload))
        XCTAssertEqual(cardStore.load(), cardPayload)

        let mismatchedSchema = Data(#"{"schemaVersion":99,"status":"ready","generatedAtEpochMillis":1,"recentTotalsCents":[]}"#.utf8)
        try mismatchedSchema.write(to: cardURL)
        XCTAssertNil(cardStore.load())

        let oversized = Data(repeating: 0x20, count: WidgetSnapshotFileStore<PowerWidgetPayload>.maxBytes + 10)
        try oversized.write(to: cardURL)
        XCTAssertNil(cardStore.load())

        let powerURL = dir.appendingPathComponent(PowerWidgetStore.filename)
        let powerStore = PowerWidgetStore(fileURL: powerURL)
        let powerPayload = PowerWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: 1000,
            building: "荟萃苑 1号楼",
            room: "101",
            kwh: "55.5",
            recordedAtEpochMillis: 2000,
            isQueried: true
        )
        XCTAssertTrue(powerStore.save(powerPayload))
        XCTAssertEqual(powerStore.load(), powerPayload)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        XCTAssertFalse(cardStore.clear())
        XCTAssertFalse(powerStore.clear())

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        XCTAssertTrue(cardStore.clear())
        XCTAssertTrue(powerStore.clear())

        let todoURL = dir.appendingPathComponent(TodoWidgetStore.filename)
        let todoStore = TodoWidgetStore(fileURL: todoURL)
        let todoPayload = TodoWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: 1000,
            incompleteCount: 1,
            completedCount: 2,
            sortModeRawValue: "date",
            tasks: [TodoWidgetTask(id: "t1", title: "交作业", dueAtEpochMillis: 5000, importance: .high)]
        )
        XCTAssertTrue(todoStore.save(todoPayload))
        XCTAssertEqual(todoStore.load(), todoPayload)
        XCTAssertTrue(todoStore.clear())
        XCTAssertNil(todoStore.load())
    }

    func testClockHelpersFormatUpdatedTimeDeadlinesAndMidnight() throws {
        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 900)) // 15:00
        let sameDay = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 525)) // 08:45
        let earlierDay = try XCTUnwrap(WidgetCampusClock.date(on: "2026-09-02", minute: 495)) // 08:15
        let priorYear = try XCTUnwrap(WidgetCampusClock.date(on: "2025-12-31", minute: 1410)) // 23:30

        XCTAssertEqual(WidgetCampusClock.shortUpdatedLabel(from: sameDay, relativeTo: now), "08:45")
        XCTAssertEqual(WidgetCampusClock.shortUpdatedLabel(from: earlierDay, relativeTo: now), "09-02 08:15")
        XCTAssertEqual(WidgetCampusClock.shortUpdatedLabel(from: priorYear, relativeTo: now), "2025-12-31 23:30")
        XCTAssertEqual(WidgetCampusClock.monthDayClock(sameDay), "10月15日 08:45")

        let expectedMidnight = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-16", minute: 0))
        XCTAssertEqual(WidgetCampusClock.nextMidnight(after: now), expectedMidnight)
    }

    func testCardBalanceWidgetPresentationAllStatesDeltaAndLowBalance() throws {
        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 600))
        let fetchedAt = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 540))
        let fetchedMillis = Int64(fetchedAt.timeIntervalSince1970 * 1000)

        let nilPres = CardBalanceWidgetPresentation.build(from: nil, now: now)
        XCTAssertEqual(nilPres.mode, .state(headline: "尚未绑定", detail: "打开应用设置学校账号", isWarning: false))
        XCTAssertEqual(nilPres.deepLinkURL, CompanionWidgetDeepLink.accountURL)

        let readyPayload = CardBalanceWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: fetchedMillis,
            balanceCents: 1250,
            transitionCents: 250,
            totalCents: 1500,
            balanceText: "12.50",
            transitionText: "2.50",
            totalBalanceText: "15.00",
            fetchedAtEpochMillis: fetchedMillis,
            recentTotalsCents: [2350, 1500]
        )
        let readyPres = CardBalanceWidgetPresentation.build(from: readyPayload, now: now)
        guard case .balance(let balance) = readyPres.mode else {
            return XCTFail("Expected ready balance")
        }
        XCTAssertEqual(balance.totalText, "15.00")
        XCTAssertEqual(balance.updatedLabel, "09:00 更新")
        XCTAssertEqual(balance.deltaText, "-8.50")
        XCTAssertFalse(balance.isPositiveDelta)
        XCTAssertTrue(balance.isLowBalance)
        XCTAssertEqual(balance.mainRatio, 1250.0 / 1500.0, accuracy: 0.0001)
        XCTAssertEqual(readyPres.deepLinkURL, CompanionWidgetDeepLink.cardBalanceURL)

        let stateChecks: [(CardBalanceWidgetStatus, String, URL)] = [
            (.loading, "正在读取账号", CompanionWidgetDeepLink.cardBalanceURL),
            (.cleaning, "清理中", CompanionWidgetDeepLink.cardBalanceURL),
            (.reconfigure, "需重新保存", CompanionWidgetDeepLink.accountURL),
            (.invalidStudentID, "无法查询", CompanionWidgetDeepLink.accountURL),
            (.noAccount, "尚未绑定", CompanionWidgetDeepLink.accountURL),
            (.ready, "尚未查询", CompanionWidgetDeepLink.cardBalanceURL)
        ]
        for (status, expectedHeadline, expectedURL) in stateChecks {
            let p = CardBalanceWidgetPayload(
                schemaVersion: 1,
                status: status,
                generatedAtEpochMillis: 1000,
                balanceCents: nil,
                transitionCents: nil,
                totalCents: nil,
                balanceText: nil,
                transitionText: nil,
                totalBalanceText: nil,
                fetchedAtEpochMillis: nil,
                recentTotalsCents: []
            )
            let built = CardBalanceWidgetPresentation.build(from: p, now: now)
            guard case .state(let headline, _, _) = built.mode else {
                return XCTFail("Expected state mode for \(status)")
            }
            XCTAssertEqual(headline, expectedHeadline)
            XCTAssertEqual(built.deepLinkURL, expectedURL)
        }
    }

    func testPowerWidgetPresentationAndTimeline() throws {
        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 600))
        let recorded = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 495))
        let recordedMillis = Int64(recorded.timeIntervalSince1970 * 1000)

        let emptyPres = PowerWidgetPresentation.build(from: nil, now: now)
        XCTAssertEqual(emptyPres.mode, .empty(buildingLabel: "未设置房间", headline: "尚未查询", detail: "先在应用查询或记录一次"))
        XCTAssertEqual(emptyPres.deepLinkURL, CompanionWidgetDeepLink.powerURL)

        let lowPayload = PowerWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: recordedMillis,
            building: "10号公寓",
            room: "408",
            kwh: "12.34",
            recordedAtEpochMillis: recordedMillis,
            isQueried: false
        )
        let lowPres = PowerWidgetPresentation.build(from: lowPayload, now: now)
        guard case .reading(let reading) = lowPres.mode else {
            return XCTFail("Expected reading")
        }
        XCTAssertEqual(reading.sourceLabel, "手工记录")
        XCTAssertEqual(reading.updatedLabel, "08:15 更新")
        XCTAssertTrue(reading.isLowPower)

        let timeline = PowerWidgetTimeline.entryDates(for: lowPayload, from: now)
        XCTAssertEqual(timeline.entries.count, 2)
        XCTAssertEqual(timeline.reloadAfter, WidgetCampusClock.nextMidnight(after: now))
    }

    func testTodoWidgetPresentationOverdueOverflowStatesAndTimelineBoundaries() throws {
        let now = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 600)) // 10:00
        let overdueDate = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 480)) // 08:00
        let soonTodayDate = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-15", minute: 1200)) // 20:00
        let tomorrowDate = try XCTUnwrap(WidgetCampusClock.date(on: "2026-10-16", minute: 600)) // next day

        let readFailedPayload = TodoWidgetPayload(
            schemaVersion: 1,
            status: .readFailed,
            generatedAtEpochMillis: 1000,
            incompleteCount: 0,
            completedCount: 0,
            sortModeRawValue: "date",
            tasks: []
        )
        let failedPres = TodoWidgetPresentation.build(from: readFailedPayload, now: now)
        XCTAssertEqual(failedPres.countLabel, "—")
        XCTAssertFalse(failedPres.canCreateTask)
        XCTAssertEqual(failedPres.mode, .readFailed(headline: "读取失败", detail: "打开应用重试"))

        let readyPayload = TodoWidgetPayload(
            schemaVersion: 1,
            status: .ready,
            generatedAtEpochMillis: 1000,
            incompleteCount: 5,
            completedCount: 1,
            sortModeRawValue: "importance",
            tasks: [
                TodoWidgetTask(id: "id-1", title: "过期作业", dueAtEpochMillis: Int64(overdueDate.timeIntervalSince1970 * 1000), importance: .high),
                TodoWidgetTask(id: "id-2", title: "今晚提交", dueAtEpochMillis: Int64(soonTodayDate.timeIntervalSince1970 * 1000), importance: .normal),
                TodoWidgetTask(id: "id-3", title: "明天任务", dueAtEpochMillis: Int64(tomorrowDate.timeIntervalSince1970 * 1000), importance: .low)
            ]
        )
        let pres = TodoWidgetPresentation.build(from: readyPayload, now: now)
        XCTAssertEqual(pres.countLabel, "5 项未完成")
        XCTAssertEqual(pres.overdueCount, 1)
        XCTAssertTrue(pres.canCreateTask)

        let smallSlice = pres.visibleRows(limit: 2)
        XCTAssertEqual(smallSlice.rows.map(\.id), ["id-1", "id-2"])
        XCTAssertEqual(smallSlice.overflow, 3)
        XCTAssertTrue(smallSlice.rows[0].isOverdue)
        XCTAssertEqual(smallSlice.rows[0].deadlineLabel, "已逾期 · 截止 10月15日 08:00")
        XCTAssertFalse(smallSlice.rows[1].isOverdue)
        XCTAssertEqual(smallSlice.rows[1].deadlineLabel, "截止 10月15日 20:00")
        XCTAssertEqual(smallSlice.rows[0].deepLinkURL.absoluteString, "upcpocket://todo?id=id-1")

        let timeline = TodoWidgetTimeline.entryDates(for: readyPayload, from: now)
        let expectedMidnight = WidgetCampusClock.nextMidnight(after: now)
        XCTAssertEqual(timeline.entries, [now, soonTodayDate, expectedMidnight])
        XCTAssertEqual(timeline.reloadAfter, expectedMidnight)
    }

    func testCardBalanceWidgetBridgeSkipsUnsettledSyncStripsPIIAndHandlesReadOnlyCleanupFailure() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("card-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let fileURL = dir.appendingPathComponent(CardBalanceWidgetStore.filename)
        let store = CardBalanceWidgetStore(fileURL: fileURL)

        var reloads = 0
        let bridge = CardBalanceWidgetBridge(fileURL: fileURL, reloadWidgets: { reloads += 1 })
        let account = SchoolAccountModel(vault: WidgetCardTestVault(username: "2207099999"))
        let service = WidgetCardTestService()
        let model = CardBalanceModel(service: service)

        // Loading state before restore must skip write
        await bridge.sync(cardBalance: model, account: account)
        XCTAssertNil(store.load())
        XCTAssertEqual(reloads, 0)

        let fetchedAt = Date(timeIntervalSince1970: 1_760_000_000)
        service.cachedResult = .success(CardBalancePayload(
            snapshot: CardBalanceDisplay(
                balanceCents: 5000,
                transitionCents: 1000,
                totalCents: 6000,
                balanceText: "50.00",
                transitionText: "10.00",
                totalBalanceText: "60.00",
                fetchedAt: fetchedAt
            ),
            history: [
                CardBalanceSampleItem(epochMillis: 2000, fetchedAt: fetchedAt, balanceCents: 5000, transitionCents: 1000, totalCents: 6000, totalBalanceText: "60.00"),
                CardBalanceSampleItem(epochMillis: 1000, fetchedAt: fetchedAt.addingTimeInterval(-3600), balanceCents: 7000, transitionCents: 1000, totalCents: 8000, totalBalanceText: "80.00")
            ]
        ))
        account.restore()
        await model.restore(account: account)

        await bridge.sync(cardBalance: model, account: account)
        XCTAssertEqual(reloads, 1)
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.status, .ready)
        XCTAssertEqual(loaded.totalBalanceText, "60.00")
        XCTAssertEqual(loaded.recentTotalsCents, [8000, 6000])

        let jsonString = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(jsonString.contains("2207099999"))
        XCTAssertFalse(jsonString.contains("studentId"))

        // Deduplicated second sync does not reload again
        await bridge.sync(cardBalance: model, account: account)
        XCTAssertEqual(reloads, 1)

        // Read-only failure sets cleanupPending, throws, and blocks new writes until recovered
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        do {
            _ = try await bridge.clearForAccountChange()
            XCTFail("Expected a cleanup error")
        } catch {
            guard case SchoolAccountError.cleanup = error else {
                return XCTFail("Expected cleanup error, got \(error)")
            }
        }
        XCTAssertTrue(bridge.cleanupPending)
        await bridge.sync(cardBalance: model, account: account)
        XCTAssertTrue(bridge.cleanupPending)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let cleared = try await bridge.clearForAccountChange()
        XCTAssertTrue(cleared)
        XCTAssertFalse(bridge.cleanupPending)
        let afterClear = try XCTUnwrap(store.load())
        XCTAssertEqual(afterClear.status, .noAccount)
        XCTAssertNil(afterClear.totalCents)
    }

    func testPowerAndTodoWidgetBridgesTrackChangesAndFailureStates() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("power-todo-bridges-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Power bridge skips until restored
        let powerURL = dir.appendingPathComponent(PowerWidgetStore.filename)
        let powerStore = PowerWidgetStore(fileURL: powerURL)
        var powerReloads = 0
        let powerBridge = PowerWidgetBridge(fileURL: powerURL, reloadWidgets: { powerReloads += 1 })
        let powerStorage = WidgetPowerTestStorage()
        let powerModel = PowerModel(storage: powerStorage, defaults: testDefaults())

        await powerBridge.sync(power: powerModel)
        XCTAssertNil(powerStore.load())
        XCTAssertEqual(powerReloads, 0)

        await powerModel.restore()
        await powerBridge.sync(power: powerModel)
        XCTAssertEqual(powerReloads, 1)
        XCTAssertEqual(powerStore.load()?.status, .empty)

        await powerModel.save(building: "8号楼", room: "212", kwh: "42.5")
        await powerBridge.sync(power: powerModel)
        XCTAssertEqual(powerReloads, 2)
        let powerSaved = try XCTUnwrap(powerStore.load())
        XCTAssertEqual(powerSaved.status, .ready)
        XCTAssertEqual(powerSaved.building, "8号楼")
        XCTAssertEqual(powerSaved.room, "212")
        XCTAssertEqual(powerSaved.kwh, "42.5")

        // Todo bridge caps tasks to maxTasks, keeps counts & ordering, reports readFailed on corruption
        let todoURL = dir.appendingPathComponent(TodoWidgetStore.filename)
        let todoStore = TodoWidgetStore(fileURL: todoURL)
        var todoReloads = 0
        let todoBridge = TodoWidgetBridge(fileURL: todoURL, reloadWidgets: { todoReloads += 1 })

        let planner = LocalPlanner(defaults: testDefaults())
        for idx in 1...14 {
            _ = planner.saveItem(
                title: "任务 \(idx)",
                scheduledAt: nil,
                todo: PlannerTodoDetails(dueAt: nil, importance: idx == 14 ? .high : .normal)
            )
        }
        _ = planner.setTodoSortMode(.importance)
        await todoBridge.sync(planner: planner)
        XCTAssertEqual(todoReloads, 1)
        let todoLoaded = try XCTUnwrap(todoStore.load())
        XCTAssertEqual(todoLoaded.status, .ready)
        XCTAssertEqual(todoLoaded.incompleteCount, 14)
        XCTAssertEqual(todoLoaded.tasks.count, TodoWidgetPayload.maxTasks)
        XCTAssertEqual(todoLoaded.tasks.first?.title, "任务 14")
        XCTAssertEqual(todoLoaded.tasks.first?.importance, .high)

        let brokenDefaults = testDefaults()
        brokenDefaults.set(Data("corrupted-json".utf8), forKey: "localPlanner.v1")
        let brokenPlanner = LocalPlanner(defaults: brokenDefaults)
        await todoBridge.sync(planner: brokenPlanner)
        XCTAssertEqual(todoReloads, 2)
        XCTAssertEqual(todoStore.load()?.status, .readFailed)
    }
}
