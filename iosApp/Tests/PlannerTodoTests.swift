import XCTest
@testable import UPCPocket

@MainActor
final class PlannerTodoTests: XCTestCase {
    private func store() -> UserDefaults { UserDefaults(suiteName: "PlannerTodoTests.\(UUID())")! }
    private let t = Date(timeIntervalSinceReferenceDate: 10_000)

    func testLegacySnapshotAndOldSavePreserveDetails() throws {
        let defaults = store()
        let legacy = """
        {"items":[{"id":"11111111-1111-1111-1111-111111111111","title":"旧","isCompleted":false,"scheduledAt":100,"reminderAt":200},{"id":"22222222-2222-2222-2222-222222222222","title":"旧二","isCompleted":false}],"records":[],"timer":{"phase":"work","minutes":5,"pausedSeconds":100}}
        """
        defaults.set(Data(legacy.utf8), forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: defaults, now: t)
        XCTAssertNil(model.storageIssue)
        XCTAssertEqual(model.todoItems(completed: false).map(\.title), ["旧", "旧二"])
        let id = try XCTUnwrap(model.allItems.first?.id)
        XCTAssertNil(model.allItems[0].todo)
        let due = t.addingTimeInterval(500)
        model.saveItem(id: id, title: "新", scheduledAt: Date(timeIntervalSinceReferenceDate: 100), reminderAt: Date(timeIntervalSinceReferenceDate: 200), todo: .init(dueAt: due, importance: .high), now: t)
        model.saveItem(id: id, title: "再改", scheduledAt: Date(timeIntervalSinceReferenceDate: 100), reminderAt: Date(timeIntervalSinceReferenceDate: 200), now: t)
        let restored = LocalPlanner(defaults: defaults, now: t)
        XCTAssertEqual(restored.allItems[0].todo, .init(dueAt: due, importance: .high))
        XCTAssertEqual(restored.allItems[0].scheduledAt, Date(timeIntervalSinceReferenceDate: 100))
        XCTAssertEqual(restored.allItems[0].reminderAt, Date(timeIntervalSinceReferenceDate: 200))
        XCTAssertEqual(restored.remaining(now: t), 100)
        XCTAssertEqual(restored.allItems[0].id, id)
    }

    func testOrderingManualPersistenceAndStaleMoves() throws {
        let defaults = store(), model = LocalPlanner(defaults: defaults, now: t)
        let a = try XCTUnwrap(model.saveItem(title: "A", scheduledAt: nil, reminderAt: t, todo: .init(dueAt: t.addingTimeInterval(10), importance: .low), now: t))
        let b = try XCTUnwrap(model.saveItem(title: "B", scheduledAt: nil, todo: .init(dueAt: t.addingTimeInterval(20), importance: .high), now: t))
        let c = try XCTUnwrap(model.saveItem(title: "C", scheduledAt: nil, now: t.addingTimeInterval(1)))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [a, b, c])
        XCTAssertTrue(model.setTodoSortMode(.importance))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [b, c, a])
        XCTAssertTrue(model.setTodoSortMode(.manual))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [a, b, c])
        XCTAssertFalse(model.moveTodoItem(b, direction: .up, expectedNeighbor: c))
        XCTAssertTrue(model.moveTodoItem(b, direction: .up, expectedNeighbor: a))
        XCTAssertFalse(model.moveTodoItem(b, direction: .up, expectedNeighbor: a))
        let d = try XCTUnwrap(model.saveItem(title: "D", scheduledAt: nil, now: t))
        model.toggleItem(a, now: t)
        XCTAssertFalse(model.moveTodoItem(b, direction: .down, expectedNeighbor: a))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [b, c, d])
        XCTAssertEqual(model.todoItems(completed: true).map(\.id), [a])
        model.toggleItem(a, now: t.addingTimeInterval(1))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [b, a, c, d])
        model.deleteItem(c)
        XCTAssertTrue(model.setTodoSortMode(.date))
        XCTAssertTrue(model.setTodoSortMode(.manual))
        let restored = LocalPlanner(defaults: defaults, now: t)
        XCTAssertEqual(restored.todoSortMode, .manual)
        XCTAssertEqual(restored.todoItems(completed: false).map(\.id), [b, a, d])
        XCTAssertEqual(restored.allItems.first { $0.id == a }?.reminderAt, t)
        XCTAssertEqual(restored.allItems.first { $0.id == a }?.todo?.dueAt, t.addingTimeInterval(10))
    }

    func testCompletedOrderingAndInvalidStorage() throws {
        let defaults = store(), model = LocalPlanner(defaults: defaults, now: t)
        let first = try XCTUnwrap(model.saveItem(title: "低", scheduledAt: nil, todo: .init(importance: .low), now: t))
        let second = try XCTUnwrap(model.saveItem(title: "高", scheduledAt: nil, todo: .init(importance: .high), now: t))
        model.toggleItem(second, now: t)
        model.toggleItem(first, now: t.addingTimeInterval(1))
        XCTAssertEqual(model.todoItems(completed: true).map(\.id), [first, second])
        XCTAssertTrue(model.setTodoSortMode(.importance))
        XCTAssertEqual(model.todoItems(completed: true).map(\.id), [second, first])
        let bad = store(), data = Data("bad".utf8)
        bad.set(data, forKey: "localPlanner.v1")
        let broken = LocalPlanner(defaults: bad)
        XCTAssertFalse(broken.setTodoSortMode(.manual))
        XCTAssertFalse(broken.moveTodoItem(first, direction: .up, expectedNeighbor: second))
        XCTAssertEqual(bad.data(forKey: "localPlanner.v1"), data)
    }
    func testEqualKnownTimesUseIDAndLegacyTiesKeepPosition() throws {
        let defaults = store()
        let fixture = """
        {"items":[{"id":"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF","title":"截止后","isCompleted":false,"todo":{"dueAt":20000,"importance":"normal"},"createdAt":1},{"id":"11111111-1111-1111-1111-111111111111","title":"截止先","isCompleted":false,"todo":{"dueAt":20000,"importance":"normal"},"createdAt":2},{"id":"EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE","title":"旧一","isCompleted":false},{"id":"22222222-2222-2222-2222-222222222222","title":"旧二","isCompleted":false},{"id":"DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD","title":"新后","isCompleted":false,"createdAt":10},{"id":"33333333-3333-3333-3333-333333333333","title":"新先","isCompleted":false,"createdAt":10}],"records":[]}
        """
        defaults.set(Data(fixture.utf8), forKey: "localPlanner.v1")
        let model = LocalPlanner(defaults: defaults, now: t)
        XCTAssertEqual(model.todoItems(completed: false).map(\.title), ["截止先", "截止后", "新先", "新后", "旧一", "旧二"])
        let first = try XCTUnwrap(model.allItems.first { $0.title == "新后" }?.id)
        let second = try XCTUnwrap(model.allItems.first { $0.title == "新先" }?.id)
        model.toggleItem(first, now: t)
        model.toggleItem(second, now: t)
        XCTAssertEqual(model.todoItems(completed: true).map(\.id), [second, first])
    }

    func testStaleCompletionIsIgnoredAndRestoreReturnsCurrentReminder() throws {
        let defaults = store(), model = LocalPlanner(defaults: defaults, now: t)
        let oldReminder = t.addingTimeInterval(100)
        let newReminder = t.addingTimeInterval(200)
        let id = try XCTUnwrap(model.saveItem(title: "任务", scheduledAt: nil, reminderAt: oldReminder, now: t))
        let finished = try XCTUnwrap(model.toggleItem(id, expectedCompleted: false, now: t))
        XCTAssertTrue(finished.isCompleted)
        XCTAssertEqual(finished.completedAt, t)
        XCTAssertNil(model.toggleItem(id, expectedCompleted: false, now: t.addingTimeInterval(1)))
        XCTAssertEqual(model.allItems.first?.completedAt, t)
        XCTAssertTrue(model.allItems.first?.isCompleted == true)
        model.saveItem(id: id, title: "任务", scheduledAt: nil, reminderAt: newReminder, now: t)
        let restored = try XCTUnwrap(model.toggleItem(id, expectedCompleted: true, now: t.addingTimeInterval(2)))
        XCTAssertFalse(restored.isCompleted)
        XCTAssertNil(restored.completedAt)
        XCTAssertEqual(restored.reminderAt, newReminder)
        XCTAssertNil(model.toggleItem(UUID(), expectedCompleted: false))
        XCTAssertTrue(try XCTUnwrap(model.toggleItem(id)).isCompleted)
        XCTAssertEqual(LocalPlanner(defaults: defaults, now: t).allItems.first?.reminderAt, newReminder)
    }

    func testReminderAttemptRejectsABAAndPreservesNewAttempt() throws {
        let model = LocalPlanner(defaults: store(), now: t)
        let reminder = t.addingTimeInterval(100)
        let id = try XCTUnwrap(model.saveItem(title: "任务", scheduledAt: nil, reminderAt: reminder, now: t))
        let beforeCompletion = model.beginReminderAttempt(for: id)
        XCTAssertNotNil(model.toggleItem(id, expectedCompleted: false, now: t))
        XCTAssertNotNil(model.toggleItem(id, expectedCompleted: true, now: t))
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: beforeCompletion))
        let afterCompletion = model.beginReminderAttempt(for: id)
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: beforeCompletion))
        XCTAssertTrue(model.finishReminderAttempt(for: id, attempt: afterCompletion))
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: afterCompletion))

        let beforeChange = model.beginReminderAttempt(for: id)
        model.saveItem(id: id, title: "任务", scheduledAt: nil, reminderAt: reminder.addingTimeInterval(60), now: t)
        model.saveItem(id: id, title: "任务", scheduledAt: nil, reminderAt: reminder, now: t)
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: beforeChange))
        let afterChange = model.beginReminderAttempt(for: id)
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: beforeChange))
        XCTAssertTrue(model.finishReminderAttempt(for: id, attempt: afterChange))

        let unaffected = model.beginReminderAttempt(for: id)
        model.saveItem(id: id, title: "任务", scheduledAt: nil, reminderAt: reminder,
                       todo: .init(dueAt: t, importance: .high), now: t)
        XCTAssertTrue(model.finishReminderAttempt(for: id, attempt: unaffected))
        let deleted = model.beginReminderAttempt(for: id)
        model.deleteItem(id)
        XCTAssertFalse(model.finishReminderAttempt(for: id, attempt: deleted))
    }

    func testSettledScheduleWaitsForNewQueueTail() async {
        let id = UUID()
        for (firstResult, secondResult): (Set<UUID>, Set<UUID>) in [([], [id]), ([id], [])] {
            let queue = TaskReminderUpdateQueue()
            let firstStarted = expectation(description: "first started")
            let secondStarted = expectation(description: "second started")
            let waiting = expectation(description: "waiting for first tail")
            let settled = expectation(description: "settled")
            var events: [String] = []
            var releaseFirst: CheckedContinuation<Void, Never>?
            var releaseSecond: CheckedContinuation<Void, Never>?
            var result: Set<UUID>?

            _ = queue.enqueue {
                events.append("first started")
                firstStarted.fulfill()
                await withCheckedContinuation { releaseFirst = $0 }
                events.append("first finished")
                return firstResult
            }
            await fulfillment(of: [firstStarted], timeout: 2)
            guard let firstGate = releaseFirst else { XCTFail("First operation did not start"); return }
            let waiter = Task {
                waiting.fulfill()
                result = await queue.settledSchedule()
                settled.fulfill()
            }
            await fulfillment(of: [waiting], timeout: 2)
            _ = queue.enqueue {
                events.append("second started")
                secondStarted.fulfill()
                await withCheckedContinuation { releaseSecond = $0 }
                events.append("second finished")
                return secondResult
            }
            XCTAssertEqual(events, ["first started"])
            firstGate.resume()
            await fulfillment(of: [secondStarted], timeout: 2)
            guard let secondGate = releaseSecond else { waiter.cancel(); XCTFail("Second operation did not start"); return }
            XCTAssertEqual(events, ["first started", "first finished", "second started"])
            XCTAssertNil(result)
            secondGate.resume()
            await fulfillment(of: [settled], timeout: 2)
            XCTAssertEqual(result, secondResult)
            XCTAssertEqual(events, ["first started", "first finished", "second started", "second finished"])
        }
    }

    func testReminderFeedbackTracksOnlyCurrentItemAndDeduplicates() throws {
        let model = LocalPlanner(defaults: store(), now: t)
        let reminder = t.addingTimeInterval(100)
        let id = try XCTUnwrap(model.saveItem(title: "任务", scheduledAt: nil, reminderAt: reminder, now: t))
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        XCTAssertEqual(model.reminderFailures.map(\.id), [id])
        XCTAssertEqual(model.reminderFailures.first?.title, "任务")
        model.updateReminderFeedback(id: id, reminder: reminder.addingTimeInterval(1), scheduled: [id])
        XCTAssertEqual(model.reminderFailures.map(\.id), [id])
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [id])
        XCTAssertTrue(model.reminderFailures.isEmpty)
        model.saveItem(id: id, title: "改名", scheduledAt: nil, reminderAt: reminder.addingTimeInterval(1), now: t)
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        XCTAssertTrue(model.reminderFailures.isEmpty)
        let current = reminder.addingTimeInterval(1)
        model.updateReminderFeedback(id: id, reminder: current, scheduled: [])
        XCTAssertEqual(model.reminderFailures.first?.title, "改名")
        _ = model.toggleItem(id, expectedCompleted: false, now: t)
        model.updateReminderFeedback(id: id, reminder: current, scheduled: [])
        XCTAssertTrue(model.reminderFailures.isEmpty)
        model.deleteItem(id)
        model.updateReminderFeedback(id: id, reminder: current, scheduled: [])
        XCTAssertTrue(model.reminderFailures.isEmpty)
    }

    func testReminderRetryRequiresCurrentFutureFailureAndNoAttempt() throws {
        let model = LocalPlanner(defaults: store(), now: t)
        let reminder = t.addingTimeInterval(100.8)
        let id = try XCTUnwrap(model.saveItem(title: "任务", scheduledAt: nil, reminderAt: reminder, now: t))
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        XCTAssertEqual(model.reminderFailures.first?.reminder, reminder)
        XCTAssertEqual(model.reminderRetryTime(for: id, now: t), reminder)
        model.saveItem(id: id, title: "改名", scheduledAt: nil, reminderAt: reminder, now: t)
        XCTAssertEqual(model.reminderRetryTime(for: id, now: t), reminder)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t.addingTimeInterval(100)))
        let attempt = model.beginReminderAttempt(for: id)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        XCTAssertTrue(model.finishReminderAttempt(for: id, attempt: attempt))
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        XCTAssertEqual(model.reminderRetryTime(for: id, now: t), reminder)
        let retry = model.beginReminderAttempt(for: id)
        XCTAssertTrue(model.finishReminderAttempt(for: id, attempt: retry))
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [id])
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        XCTAssertTrue(model.reminderFailures.isEmpty)
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        model.dismissReminderFailure(id)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        model.updateReminderFeedback(id: id, reminder: reminder, scheduled: [])
        model.saveItem(id: id, title: "改名", scheduledAt: nil, reminderAt: reminder.addingTimeInterval(1), now: t)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        model.updateReminderFeedback(id: id, reminder: reminder.addingTimeInterval(1), scheduled: [])
        _ = model.toggleItem(id, expectedCompleted: false, now: t)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
        model.deleteItem(id)
        XCTAssertNil(model.reminderRetryTime(for: id, now: t))
    }

    func testPreferredReminderUsesFreeSlotWithoutDisplacingMatchingRequest() {
        let a = TaskReminder(id: UUID(), time: t.addingTimeInterval(200))
        let b = TaskReminder(id: UUID(), time: t.addingTimeInterval(100))
        let prefix = "task."
        let free = TaskReminderPlan.make(reminders: [b, a], existing: [:], capacity: 1,
                                         prefix: prefix, preferredID: a.id)
        XCTAssertEqual(free.toAdd, [a])
        XCTAssertTrue(free.obsolete.isEmpty)
        let normal = TaskReminderPlan.make(reminders: [b, a], existing: [:], capacity: 1,
                                           prefix: prefix, preferredID: nil)
        XCTAssertEqual(normal.toAdd, [b])
        let bID = prefix + b.id.uuidString
        let full = TaskReminderPlan.make(reminders: [b, a], existing: [bID: b.fireDate], capacity: 1,
                                         prefix: prefix, preferredID: a.id)
        XCTAssertEqual(full.matching, [bID])
        XCTAssertTrue(full.obsolete.isEmpty)
        XCTAssertTrue(full.toAdd.isEmpty)
    }

    func testDeleteWithUndoRestoresItemAndManualOrder() throws {
        let defaults = store(), model = LocalPlanner(defaults: defaults, now: t)
        let a = try XCTUnwrap(model.saveItem(title: "第一", scheduledAt: nil, now: t))
        let b = try XCTUnwrap(model.saveItem(title: "第二", scheduledAt: nil, now: t.addingTimeInterval(1)))
        let c = try XCTUnwrap(model.saveItem(title: "第三", scheduledAt: nil, now: t.addingTimeInterval(2)))
        XCTAssertTrue(model.setTodoSortMode(.manual))
        let initialOrder = model.todoItems(completed: false).map(\.id)
        XCTAssertEqual(Set(initialOrder), Set([a, b, c]))
        let middle = initialOrder[1]

        let deleted = try XCTUnwrap(model.deleteItemWithUndo(middle))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), [initialOrder[0], initialOrder[2]])

        XCTAssertTrue(model.restoreDeletedItem(deleted))
        XCTAssertEqual(model.todoItems(completed: false).map(\.id), initialOrder)
        let restored = LocalPlanner(defaults: defaults, now: t)
        XCTAssertEqual(restored.todoItems(completed: false).map(\.id), initialOrder)
    }

    func testUnarchiveTagRestoresSelection() throws {
        let defaults = store(), model = LocalPlanner(defaults: defaults, now: t)
        XCTAssertTrue(model.createTag("高数"))
        let tagID = try XCTUnwrap(model.selectedTagID)

        model.archiveTag(tagID)
        XCTAssertFalse(model.activeTags.contains { $0.id == tagID })
        XCTAssertNil(model.selectedTagID)

        XCTAssertTrue(model.unarchiveTag(tagID, restoreSelection: true))
        XCTAssertTrue(model.activeTags.contains { $0.id == tagID })
        XCTAssertEqual(model.selectedTagID, tagID)
    }

    func testToastCenterStatusUndoAndDismiss() {
        let center = PocketToastCenter()
        center.showStatus("已复制电话")
        XCTAssertEqual(center.current?.message, "已复制电话")
        XCTAssertNil(center.current?.actionTitle)

        var undone = 0
        center.showUndo("已删除事项") { undone += 1 }
        XCTAssertEqual(center.current?.actionTitle, "撤销")
        center.triggerAction()
        XCTAssertEqual(undone, 1)
        XCTAssertEqual(center.current?.message, "已撤销")

        center.triggerAction()
        XCTAssertEqual(undone, 1)

        center.dismiss()
        XCTAssertNil(center.current)
    }

}
