import XCTest
@testable import UPCPocket

@MainActor
final class PlannerTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "PlannerTests.\(UUID())")! }

    func testEditingCompletionDeletionAndPersistence() {
        let store = defaults()
        let model = LocalPlanner(defaults: store)
        let date = ISO8601DateFormatter().date(from: "2025-08-31T16:30:00Z")!
        model.saveItem(title: "  开会  ", scheduledAt: date)
        model.saveItem(title: "未排期", scheduledAt: nil)
        model.saveItem(title: "  ", scheduledAt: nil)
        XCTAssertEqual(model.items(on: "2025-09-01").map(\.title), ["开会"])
        XCTAssertEqual(model.unscheduledItems.count, 1)
        let id = model.items(on: "2025-09-01")[0].id
        model.toggleItem(id)
        model.saveItem(id: id, title: "修改", scheduledAt: nil)
        let restored = LocalPlanner(defaults: store)
        XCTAssertTrue(restored.items(on: "2025-09-01").isEmpty)
        XCTAssertEqual(restored.unscheduledItems.first { $0.id == id }?.title, "修改")
        XCTAssertEqual(restored.unscheduledItems.first { $0.id == id }?.isCompleted, true)
        restored.deleteItem(id)
        XCTAssertEqual(LocalPlanner(defaults: store).unscheduledItems.count, 1)
    }

    func testReminderSurvivesEditingAndRelaunchAndRespectsCompletion() throws {
        let storage = defaults()
        let now = Date(timeIntervalSince1970: 100)
        let future = Date(timeIntervalSince1970: 200)
        let replacement = Date(timeIntervalSince1970: 250)
        let model = LocalPlanner(defaults: storage)
        let id = try XCTUnwrap(model.saveItem(title: "实验", scheduledAt: nil, reminderAt: future))
        XCTAssertEqual(TaskReminder.from(model.allItems[0], now: now)?.fireDate, future)
        model.saveItem(id: id, title: "实验改期", scheduledAt: nil, reminderAt: replacement)

        let restored = LocalPlanner(defaults: storage)
        XCTAssertEqual(restored.allItems[0].id, id)
        XCTAssertEqual(TaskReminder.from(restored.allItems[0], now: now)?.fireDate, replacement)
        XCTAssertNil(TaskReminder.from(restored.allItems[0], now: replacement))
        restored.toggleItem(id)
        XCTAssertNil(TaskReminder.from(restored.allItems[0], now: now))
        restored.toggleItem(id)
        XCTAssertNotNil(TaskReminder.from(restored.allItems[0], now: now))
        restored.deleteItem(id)
        XCTAssertTrue(LocalPlanner(defaults: storage).allItems.isEmpty)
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

    func testCorruptStorageIsNotOverwritten() {
        let store = defaults()
        let bad = Data("invalid".utf8)
        store.set(bad, forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: store)
        XCTAssertNotNil(model.storageIssue)
        model.saveItem(title: "test", scheduledAt: nil)
        XCTAssertEqual(store.data(forKey: "localPlanner.v1"), bad)
    }

    func testPendingItemsRemainVisibleAfterScheduledDay() {
        let model = LocalPlanner(defaults: defaults())
        let earlier = CampusClock.date("2025-09-01")!
        let today = CampusClock.date("2025-09-02")!
        model.saveItem(title: "应保留", scheduledAt: earlier)
        model.saveItem(title: "已完成", scheduledAt: earlier)
        model.saveItem(title: "今天", scheduledAt: today)
        model.toggleItem(model.allItems[1].id)
        XCTAssertEqual(model.overdueItems(before: "2025-09-02").map(\.title), ["应保留"])
    }
    func testFocusTagsSnapshotsAndManualDaysPersist() throws {
        let store = defaults()
        let now = ISO8601DateFormatter().date(from: "2025-09-01T16:30:00Z")!
        let model = LocalPlanner(defaults: store, now: now)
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
        let restored = LocalPlanner(defaults: store, now: now.addingTimeInterval(60))
        XCTAssertEqual(restored.records.map(\.tagName), ["数学", nil, "高数"])
        XCTAssertEqual(restored.focusedMinutes(on: "2025-09-01"), 25)
        XCTAssertEqual(restored.focusedMinutes(on: "2025-08-31"), 10)
        XCTAssertEqual(restored.focusedMinutes(on: "2025-09-02"), 1)
        restored.reconcile(now: now.addingTimeInterval(120))
        XCTAssertEqual(LocalPlanner(defaults: store, now: now.addingTimeInterval(120)).records.count, 3)
    }

    func testLegacyPausedTimerAndRecordsRestore() throws {
        let store = defaults()
        let legacy = """
        {"items":[],"records":[{"id":"11111111-1111-1111-1111-111111111111","finishedAt":0,"minutes":5}],"timer":{"phase":"work","minutes":1,"pausedSeconds":30}}
        """
        store.set(Data(legacy.utf8), forKey: "localPlanner.v1")
        let now = Date(timeIntervalSinceReferenceDate: 100)
        let model = LocalPlanner(defaults: store, now: now)
        XCTAssertNil(model.storageIssue)
        XCTAssertEqual(model.records.count, 1)
        XCTAssertEqual(model.remaining(now: now), 30)
        model.resume(now: now)
        let restored = LocalPlanner(defaults: store, now: now.addingTimeInterval(30))
        XCTAssertEqual(restored.records.count, 2)
        XCTAssertNil(restored.records.last?.tagName)
        XCTAssertEqual(LocalPlanner(defaults: store, now: now.addingTimeInterval(60)).records.count, 2)
    }

}
