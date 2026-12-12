import XCTest
@testable import UPCPocket

@MainActor
final class PlannerTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "PlannerTests.\(UUID())")! }

    func testEditingCompletionDeletionAndPersistence() async {
        let store = defaults()
        let model = LocalPlanner(defaults: store)
        await model.waitUntilRestored()
        let date = ISO8601DateFormatter().date(from: "2025-08-31T16:30:00Z")!
        model.saveItem(title: "  开会  ", scheduledAt: date)
        model.saveItem(title: "未排期", scheduledAt: nil)
        model.saveItem(title: "  ", scheduledAt: nil)
        XCTAssertEqual(model.items(on: "2025-09-01").map(\.title), ["开会"])
        XCTAssertEqual(model.unscheduledItems.count, 1)
        let id = model.items(on: "2025-09-01")[0].id
        model.toggleItem(id)
        model.saveItem(id: id, title: "修改", scheduledAt: nil)
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store)
        await restored.waitUntilRestored()
        XCTAssertTrue(restored.items(on: "2025-09-01").isEmpty)
        XCTAssertEqual(restored.unscheduledItems.first { $0.id == id }?.title, "修改")
        XCTAssertEqual(restored.unscheduledItems.first { $0.id == id }?.isCompleted, true)
        restored.deleteItem(id)
        await restored.waitForPendingWrites()
        let final = LocalPlanner(defaults: store)
        await final.waitUntilRestored()
        XCTAssertEqual(final.unscheduledItems.count, 1)
    }

    func testReminderSurvivesEditingAndRelaunchAndRespectsCompletion() async throws {
        let storage = defaults()
        let now = Date(timeIntervalSince1970: 100)
        let future = Date(timeIntervalSince1970: 200)
        let replacement = Date(timeIntervalSince1970: 250)
        let model = LocalPlanner(defaults: storage)
        await model.waitUntilRestored()
        let id = try XCTUnwrap(model.saveItem(title: "实验", scheduledAt: nil, reminderAt: future))
        XCTAssertEqual(TaskReminder.from(model.allItems[0], now: now)?.fireDate, future)
        model.saveItem(id: id, title: "实验改期", scheduledAt: nil, reminderAt: replacement)

        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: storage)
        await restored.waitUntilRestored()
        XCTAssertEqual(restored.allItems[0].id, id)
        XCTAssertEqual(TaskReminder.from(restored.allItems[0], now: now)?.fireDate, replacement)
        XCTAssertNil(TaskReminder.from(restored.allItems[0], now: replacement))
        restored.toggleItem(id)
        XCTAssertNil(TaskReminder.from(restored.allItems[0], now: now))
        restored.toggleItem(id)
        XCTAssertNotNil(TaskReminder.from(restored.allItems[0], now: now))
        restored.deleteItem(id)
        await restored.waitForPendingWrites()
        let final = LocalPlanner(defaults: storage)
        await final.waitUntilRestored()
        XCTAssertTrue(final.allItems.isEmpty)
    }

    func testReminderCapacityPreservesExistingAndReusesEditedSlot() {
        let prefix = "task."
        let base = Date(timeIntervalSince1970: 10_000)
        let existingReminders = (0..<64).map { TaskReminder(id: UUID(), time: base.addingTimeInterval(Double($0 + 1))) }
        let existing = Dictionary(uniqueKeysWithValues: existingReminders.map { (prefix + $0.id.uuidString, Optional($0.fireDate)) })
        let earlier = TaskReminder(id: UUID(), time: base)
        let full = TaskReminderPlan.make(reminders: [earlier] + existingReminders, existing: existing,
                                         capacity: 64, prefix: prefix, preferredID: earlier.id)
        XCTAssertEqual(full.matching.count, 64)
        XCTAssertTrue(full.obsolete.isEmpty)
        XCTAssertTrue(full.toAdd.isEmpty)

        let edited = TaskReminder(id: existingReminders[63].id, time: base.addingTimeInterval(1000))
        let changed = TaskReminderPlan.make(reminders: [earlier] + Array(existingReminders.prefix(63)) + [edited],
                                            existing: existing, capacity: 64, prefix: prefix, preferredID: edited.id)
        XCTAssertEqual(changed.matching.count, 63)
        XCTAssertEqual(Set(changed.obsolete), [prefix + edited.id.uuidString])
        XCTAssertEqual(changed.toAdd, [edited])

        let deleted = TaskReminderPlan.make(reminders: [earlier] + Array(existingReminders.prefix(63)),
                                            existing: existing, capacity: 64, prefix: prefix, preferredID: nil)
        XCTAssertEqual(deleted.toAdd, [earlier])
        XCTAssertEqual(Set(deleted.obsolete), [prefix + edited.id.uuidString])
    }

    func testReopenedReminderResultOnlyReportsCurrentItemFailure() {
        let reminder = Date(timeIntervalSince1970: 10_000)
        var item = PlannerItem(title: "恢复", reminderAt: reminder)
        let id = item.id
        XCTAssertTrue(ReminderReopenResult.shouldShowFailure(item: item, id: id, reminder: reminder, scheduled: []))
        XCTAssertFalse(ReminderReopenResult.shouldShowFailure(item: item, id: id, reminder: reminder, scheduled: [id]))
        XCTAssertFalse(ReminderReopenResult.shouldShowFailure(item: nil, id: id, reminder: reminder, scheduled: []))
        item.isCompleted = true
        XCTAssertFalse(ReminderReopenResult.shouldShowFailure(item: item, id: id, reminder: reminder, scheduled: []))
        item.isCompleted = false
        item.reminderAt = reminder.addingTimeInterval(60)
        XCTAssertFalse(ReminderReopenResult.shouldShowFailure(item: item, id: id, reminder: reminder, scheduled: []))
    }

    func testReopenedReminderFeedbackSurvivesCallerAndInvalidatesOldResults() async throws {
        let model = LocalPlanner(defaults: defaults())
        await model.waitUntilRestored()
        let reminder = Date(timeIntervalSince1970: 10_000)
        let id = try XCTUnwrap(model.saveItem(title: "恢复", scheduledAt: nil, reminderAt: reminder))
        var continuation: CheckedContinuation<Set<UUID>, Never>?
        let update = Task { await withCheckedContinuation { continuation = $0 } }
        while continuation == nil { await Task.yield() }
        func startFromTemporaryCaller() -> Task<Void, Never> {
            model.trackReopenedReminder(id: id, reminder: reminder, update: update)
        }
        let tracking = startFromTemporaryCaller()
        model.saveItem(id: id, title: "改名", scheduledAt: Date(timeIntervalSince1970: 500), reminderAt: reminder)
        continuation?.resume(returning: [])
        await tracking.value
        XCTAssertEqual(model.reminderFailures.first?.id, id)
        XCTAssertEqual(model.reminderFailures.first?.title, "改名")
        model.dismissReminderFailure(id)
        XCTAssertTrue(model.reminderFailures.isEmpty)

        var oldContinuation: CheckedContinuation<Set<UUID>, Never>?
        let oldUpdate = Task { await withCheckedContinuation { oldContinuation = $0 } }
        while oldContinuation == nil { await Task.yield() }
        let oldTracking = model.trackReopenedReminder(id: id, reminder: reminder, update: oldUpdate)
        model.toggleItem(id)
        model.toggleItem(id)
        oldContinuation?.resume(returning: [])
        await oldTracking.value
        XCTAssertTrue(model.reminderFailures.isEmpty)

        var editedContinuation: CheckedContinuation<Set<UUID>, Never>?
        let editedUpdate = Task { await withCheckedContinuation { editedContinuation = $0 } }
        while editedContinuation == nil { await Task.yield() }
        let editedTracking = model.trackReopenedReminder(id: id, reminder: reminder, update: editedUpdate)
        model.saveItem(id: id, title: "恢复", scheduledAt: nil, reminderAt: reminder.addingTimeInterval(60))
        editedContinuation?.resume(returning: [])
        await editedTracking.value
        XCTAssertTrue(model.reminderFailures.isEmpty)

        let successful = Task { Set([id]) }
        let successTracking = model.trackReopenedReminder(id: id, reminder: reminder.addingTimeInterval(60), update: successful)
        await successTracking.value
        XCTAssertTrue(model.reminderFailures.isEmpty)
    }

    func testCorruptStorageIsNotOverwritten() async {
        let store = defaults()
        let bad = Data("invalid".utf8)
        store.set(bad, forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: store)
        await model.waitUntilRestored()
        XCTAssertNotNil(model.storageIssue)
        model.saveItem(title: "test", scheduledAt: nil)
        XCTAssertEqual(store.data(forKey: "localPlanner.v1"), bad)
    }

    func testPendingItemsRemainVisibleAfterScheduledDay() async {
        let model = LocalPlanner(defaults: defaults())
        await model.waitUntilRestored()
        let earlier = CampusClock.date("2025-09-01")!
        let today = CampusClock.date("2025-09-02")!
        model.saveItem(title: "应保留", scheduledAt: earlier)
        model.saveItem(title: "已完成", scheduledAt: earlier)
        model.saveItem(title: "今天", scheduledAt: today)
        model.toggleItem(model.allItems[1].id)
        XCTAssertEqual(model.overdueItems(before: "2025-09-02").map(\.title), ["应保留"])
    }

    func testShanghaiScheduleOverlapsEveryCoveredDayAndExcludesEndMidnight() async throws {
        let store = defaults()
        let model = LocalPlanner(defaults: store)
        await model.waitUntilRestored()
        let start = CampusClock.date("2025-12-31")!.addingTimeInterval(22 * 3_600)
        let end = CampusClock.date("2026-01-03")!
        let id = try XCTUnwrap(model.saveItem(title: "跨年值班", scheduledAt: start, scheduledEndAt: end))
        let midnight = try XCTUnwrap(model.saveItem(title: "零点事项", scheduledAt: end))
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store)
        await restored.waitUntilRestored()

        XCTAssertTrue(restored.items(on: "2025-12-30").isEmpty)
        for day in ["2025-12-31", "2026-01-01", "2026-01-02"] {
            let items = restored.items(on: day)
            XCTAssertEqual(items.map(\.id), [id])
            XCTAssertEqual(items.first?.scheduleLabel(on: day), "2025-12-31 22:00 – 2026-01-03 00:00")
        }
        XCTAssertEqual(restored.items(on: "2026-01-03").map(\.id), [midnight])
        XCTAssertTrue(restored.overdueItems(before: "2026-01-02").isEmpty)
        XCTAssertEqual(restored.overdueItems(before: "2026-01-03").map(\.id), [id])

        let homeRows = HomeAgendaRow.sorted(courses: [], items: restored.items(on: "2026-01-01"),
                                            day: "2026-01-01", time: { _ in nil })
        XCTAssertEqual(homeRows.map(\.minute), [0])
    }

    func testLegacyPointScheduleAndTodoFieldsSurviveReadingAndSaving() async throws {
        let store = defaults()
        let date = CampusClock.date("2026-01-02")!.addingTimeInterval(8 * 3_600)
        let legacy = """
        {"items":[{"id":"11111111-1111-1111-1111-111111111111","title":"旧日程","isCompleted":false,
        "scheduledAt":\(date.timeIntervalSinceReferenceDate),"reminderAt":\(date.timeIntervalSinceReferenceDate + 30),
        "todo":{"dueAt":\(date.timeIntervalSinceReferenceDate + 60),"importance":"high"}}],
        "records":[],"todoSortMode":"manual","manualOrder":["11111111-1111-1111-1111-111111111111"]}
        """
        let data = Data(legacy.utf8)
        store.set(data, forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: store)
        await model.waitUntilRestored()
        XCTAssertNil(model.storageIssue)
        XCTAssertEqual(store.data(forKey: "localPlanner.v1"), data)
        let item = try XCTUnwrap(model.items(on: "2026-01-02").first)
        XCTAssertNil(item.scheduledEndAt)
        XCTAssertEqual(item.scheduleLabel(on: "2026-01-02"), "08:00")
        XCTAssertTrue(model.items(on: "2026-01-03").isEmpty)

        XCTAssertNil(model.saveItem(id: item.id, title: "无效", scheduledAt: date, scheduledEndAt: date))
        XCTAssertNil(model.saveItem(id: item.id, title: "无效", scheduledAt: nil, scheduledEndAt: date))
        XCTAssertEqual(store.data(forKey: "localPlanner.v1"), data)
        XCTAssertNotNil(model.saveItem(title: "新日程", scheduledAt: date, scheduledEndAt: date.addingTimeInterval(60)))
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store)
        await restored.waitUntilRestored()
        XCTAssertEqual(restored.todoSortMode, .manual)
        XCTAssertEqual(restored.todoItems(completed: false).first, item)
        XCTAssertEqual(item.reminderAt, date.addingTimeInterval(30))
        XCTAssertEqual(item.todo, .init(dueAt: date.addingTimeInterval(60), importance: .high))
    }

    func testFocusTagsSnapshotsAndManualDaysPersist() async throws {
        let store = defaults()
        let now = ISO8601DateFormatter().date(from: "2025-09-01T16:30:00Z")!
        let model = LocalPlanner(defaults: store, now: now)
        await model.waitUntilRestored()
        XCTAssertTrue(model.createTag("  高数  "))
        let id = try XCTUnwrap(model.selectedTagID)
        model.start(phase: .work, minutes: 1, now: now)
        XCTAssertTrue(model.renameTag(id, name: "数学"))
        XCTAssertTrue(model.addManualFocus(minutes: 25, daysBack: 1, now: now))
        model.archiveTag(id)
        XCTAssertNil(model.selectedTagID)
        XCTAssertTrue(model.addManualFocus(minutes: 10, daysBack: 2, now: now))
        XCTAssertFalse(model.addManualFocus(minutes: 0, daysBack: 0, now: now))
        XCTAssertFalse(model.addManualFocus(minutes: 10000, daysBack: 0, now: now))
        XCTAssertFalse(model.addManualFocus(minutes: 1, daysBack: 3, now: now))
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store, now: now.addingTimeInterval(60))
        await restored.waitUntilRestored()
        XCTAssertEqual(restored.records.map(\.tagName), ["数学", nil, "高数"])
        XCTAssertEqual(restored.focusedMinutes(on: "2025-09-01"), 25)
        XCTAssertEqual(restored.focusedMinutes(on: "2025-08-31"), 10)
        XCTAssertEqual(restored.focusedMinutes(on: "2025-09-02"), 1)
        restored.reconcile(now: now.addingTimeInterval(120))
        await restored.waitForPendingWrites()
        let final = LocalPlanner(defaults: store, now: now.addingTimeInterval(120))
        await final.waitUntilRestored()
        XCTAssertEqual(final.records.count, 3)
    }

    func testLegacyPausedTimerAndRecordsRestore() async throws {
        let store = defaults()
        let legacy = """
        {"items":[],"records":[{"id":"11111111-1111-1111-1111-111111111111","finishedAt":0,"minutes":5}],"timer":{"phase":"work","minutes":1,"pausedSeconds":30}}
        """
        store.set(Data(legacy.utf8), forKey: "localPlanner.v1")
        let now = Date(timeIntervalSinceReferenceDate: 100)
        let model = LocalPlanner(defaults: store, now: now)
        await model.waitUntilRestored()
        XCTAssertNil(model.storageIssue)
        XCTAssertEqual(model.records.count, 1)
        XCTAssertEqual(model.remaining(now: now), 30)
        model.resume(now: now)
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store, now: now.addingTimeInterval(30))
        await restored.waitUntilRestored()
        XCTAssertEqual(restored.records.count, 2)
        XCTAssertNil(restored.records.last?.tagName)
        await restored.waitForPendingWrites()
        let final = LocalPlanner(defaults: store, now: now.addingTimeInterval(60))
        await final.waitUntilRestored()
        XCTAssertEqual(final.records.count, 2)
    }

    func testFileBackedPlannerExcludesFromBackupAndMigratesLegacyDefaults() async throws {
        let legacy = defaults()
        let now = Date(timeIntervalSinceReferenceDate: 200)
        let legacyModel = LocalPlanner(defaults: legacy, now: now)
        await legacyModel.waitUntilRestored()
        legacyModel.saveItem(title: "旧日程", scheduledAt: now)
        await legacyModel.waitForPendingWrites()
        XCTAssertNotNil(legacy.data(forKey: "localPlanner.v1"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("planner-backup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("local-planner-v1.json")

        let migrated = LocalPlanner(defaults: legacy, storageURL: fileURL, now: now)
        await migrated.waitUntilRestored()
        XCTAssertNil(migrated.storageIssue)
        XCTAssertEqual(migrated.allItems.map(\.title), ["旧日程"])
        XCTAssertNil(legacy.data(forKey: "localPlanner.v1"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(try tempDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        migrated.saveItem(title: "新待办", scheduledAt: nil)
        await migrated.waitForPendingWrites()
        let reopened = LocalPlanner(defaults: defaults(), storageURL: fileURL, now: now)
        await reopened.waitUntilRestored()
        XCTAssertNil(reopened.storageIssue)
        XCTAssertEqual(reopened.allItems.map(\.title), ["旧日程", "新待办"])

        try Data("{broken".utf8).write(to: fileURL)
        let corrupted = LocalPlanner(defaults: defaults(), storageURL: fileURL, now: now)
        await corrupted.waitUntilRestored()
        XCTAssertNotNil(corrupted.storageIssue)
        XCTAssertTrue(corrupted.allItems.isEmpty)
    }

    func testRestorationAndOrderedWritesKeepAgendaRevisionIndependentOfFocus() async throws {
        let store = defaults()
        let model = LocalPlanner(defaults: store)
        XCTAssertTrue(model.isRestoring)
        XCTAssertNil(model.saveItem(title: "读取前", scheduledAt: nil))
        await model.waitUntilRestored()
        let restoredRevision = model.agendaRevision
        let id = try XCTUnwrap(model.saveItem(title: "原任务", scheduledAt: nil))
        let itemRevision = model.agendaRevision
        XCTAssertNotEqual(restoredRevision, itemRevision)
        XCTAssertTrue(model.hasPendingAgendaChanges)
        XCTAssertTrue(model.addManualFocus(minutes: 5, daysBack: 0))
        XCTAssertEqual(model.agendaRevision, itemRevision)
        let updatedID = model.saveItem(id: id, title: "修改任务", scheduledAt: nil)
        XCTAssertEqual(updatedID, id)
        let saved = await model.waitForPendingWrites()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.hasPendingAgendaChanges)

        let reopened = LocalPlanner(defaults: store)
        await reopened.waitUntilRestored()
        XCTAssertEqual(reopened.allItems.map(\.title), ["修改任务"])
        XCTAssertEqual(reopened.records.map(\.minutes), [5])
    }
}
