import XCTest
import UserNotifications
@testable import UPCPocket

@MainActor
final class FocusTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "FocusTests.\(UUID())")! }
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testPauseResumeAndCompletionAcrossRestartIsRecordedOnce() async {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 2, now: start)
        model.pause(now: start.addingTimeInterval(30))
        await model.waitForPendingWrites()
        let paused = LocalPlanner(defaults: store, now: start.addingTimeInterval(500))
        await paused.waitUntilRestored()
        XCTAssertEqual(paused.remaining(now: start.addingTimeInterval(500)), 90)
        paused.resume(now: start.addingTimeInterval(500))
        await paused.waitForPendingWrites()
        let completed = LocalPlanner(defaults: store, now: start.addingTimeInterval(600))
        await completed.waitUntilRestored()
        XCTAssertNil(completed.timer)
        XCTAssertEqual(completed.completedPhase, .work)
        await completed.waitForPendingWrites()
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.rest.rawValue)
        XCTAssertEqual(completed.records.count, 1)
        XCTAssertEqual(completed.records[0].finishedAt, start.addingTimeInterval(590))
        XCTAssertEqual(completed.records[0].minutes, 2)
        store.set(FocusPhase.work.rawValue, forKey: "focus.nextPhase")
        let final = LocalPlanner(defaults: store, now: start.addingTimeInterval(700))
        await final.waitUntilRestored()
        XCTAssertEqual(final.records.count, 1)
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.work.rawValue)
    }

    func testFractionalPauseDoesNotExtendDeadline() async {
        let model = LocalPlanner(defaults: defaults(), now: start)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 1, now: start)
        model.pause(now: start.addingTimeInterval(0.25))
        XCTAssertEqual(model.timer!.pausedSeconds!, 59.75, accuracy: 0.0001)
        model.resume(now: start.addingTimeInterval(10))
        XCTAssertEqual(model.timer!.deadline!.timeIntervalSince(start), 69.75, accuracy: 0.0001)
    }

    func testRestCancelAndInvalidDurationDoNotCreateWorkRecords() async {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 0, now: start)
        XCTAssertNil(model.timer)
        model.start(phase: .rest, minutes: 1, now: start)
        model.reconcile(now: start.addingTimeInterval(60))
        XCTAssertTrue(model.records.isEmpty)
        XCTAssertEqual(model.completedPhase, .rest)
        await model.waitForPendingWrites()
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.work.rawValue)
        model.start(phase: .work, minutes: 1, now: start)
        XCTAssertNil(model.completedPhase)
        model.cancel(now: start.addingTimeInterval(30))
        XCTAssertNil(model.timer)
        XCTAssertTrue(model.records.isEmpty)
    }

    func testCompletionUsesShanghaiDeadlineDay() async {
        let date = ISO8601DateFormatter().date(from: "2025-08-31T15:59:30Z")!
        let model = LocalPlanner(defaults: defaults(), now: date)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 1, now: date)
        model.reconcile(now: date.addingTimeInterval(120))
        XCTAssertEqual(model.focusedMinutes(on: "2025-08-31"), 0)
        XCTAssertEqual(model.focusedMinutes(on: "2025-09-01"), 1)
    }

    func testExtendPauseSkipAndStopPreserveElapsedAndTag() async {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        await model.waitUntilRestored()
        XCTAssertTrue(model.createTag("自习测试"))
        model.start(phase: .work, minutes: 3, now: start)
        model.extendFocus(now: start.addingTimeInterval(30))
        XCTAssertEqual(model.timer?.minutes, 8)
        XCTAssertEqual(model.remaining(now: start.addingTimeInterval(30)), 450)
        model.pause(now: start.addingTimeInterval(90))
        model.extendFocus(now: start.addingTimeInterval(100))
        XCTAssertEqual(model.timer?.minutes, 13)
        XCTAssertEqual(model.remaining(now: start.addingTimeInterval(500)), 690)
        model.skipFocus(workMinutes: 25, restMinutes: 5, now: start.addingTimeInterval(500))
        XCTAssertEqual(model.records.map(\.minutes), [1])
        XCTAssertEqual(model.records.first?.tagName, "自习测试")
        XCTAssertEqual(model.timer?.phase, .rest)
        XCTAssertEqual(model.timer?.tagName, "自习测试")
        await model.waitForPendingWrites()
        let restored = LocalPlanner(defaults: store, now: start.addingTimeInterval(510))
        await restored.waitUntilRestored()
        XCTAssertEqual(restored.timer?.phase, .rest)
        restored.skipFocus(workMinutes: 2, restMinutes: 5, now: start.addingTimeInterval(520))
        XCTAssertEqual(restored.timer?.phase, .work)
        restored.stopFocus(now: start.addingTimeInterval(590))
        XCTAssertNil(restored.timer)
        XCTAssertEqual(restored.records.map(\.minutes), [1, 1])
        XCTAssertEqual(restored.records.last?.tagName, "自习测试")
        restored.stopFocus(now: start.addingTimeInterval(600))
        await restored.waitForPendingWrites()
        let final = LocalPlanner(defaults: store, now: start.addingTimeInterval(600))
        await final.waitUntilRestored()
        XCTAssertEqual(final.records.count, 2)
    }

    func testSkippingRestRetainsTheTagSelectedWhenItStarted() async {
        let model = LocalPlanner(defaults: defaults(), now: start)
        await model.waitUntilRestored()
        XCTAssertTrue(model.createTag("初始标签"))
        model.start(phase: .rest, minutes: 5, now: start)
        XCTAssertTrue(model.createTag("后来选择"))
        model.skipFocus(workMinutes: 2, restMinutes: 5, now: start.addingTimeInterval(1))
        XCTAssertEqual(model.timer?.tagName, "初始标签")
        model.stopFocus(now: start.addingTimeInterval(70))
        XCTAssertEqual(model.records.first?.tagName, "初始标签")
    }

    func testSkipAndExtendAfterDeadlineDoNotDuplicateCompletion() async {
        let model = LocalPlanner(defaults: defaults(), now: start)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 1, now: start)
        model.skipFocus(workMinutes: 25, restMinutes: 5, now: start.addingTimeInterval(60))
        XCTAssertNil(model.timer)
        XCTAssertEqual(model.records.map(\.minutes), [1])
        model.extendFocus(now: start.addingTimeInterval(61))
        XCTAssertEqual(model.records.count, 1)
    }

    func testCompletionNotificationFollowsRunningDeadlineAndKeepsTodoReminders() async throws {
        let now = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) + 0.25)
        let center = FocusNotificationTestCenter()
        center.authorization = .notDetermined
        let todo = "upcpocket.task.active.fixture"
        center.pending[todo] = UNNotificationRequest(identifier: todo, content: UNMutableNotificationContent(), trigger: nil)
        let notifications = FocusNotifications(center: center, updates: TaskReminderUpdateQueue(), now: { now })
        let model = LocalPlanner(defaults: defaults(), now: now, focusNotifications: notifications)
        await model.waitUntilRestored()

        model.start(phase: .work, minutes: 2, now: now)
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertEqual(center.permissionRequests, 1)
        let work = try XCTUnwrap(center.pending[FocusNotifications.identifier])
        let trigger = try XCTUnwrap(work.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.nextTriggerDate(), now.addingTimeInterval(120.75))
        XCTAssertEqual(work.content.title, "本轮专注完成")

        model.pause(now: now.addingTimeInterval(30))
        await model.waitForPendingWrites()
        XCTAssertNil(center.pending[FocusNotifications.identifier])
        model.resume(now: now.addingTimeInterval(100))
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertEqual(center.pending[FocusNotifications.identifier]?.trigger?.calendarFireDate, now.addingTimeInterval(190.75))
        model.extendFocus(now: now.addingTimeInterval(110))
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertEqual(center.pending[FocusNotifications.identifier]?.trigger?.calendarFireDate, now.addingTimeInterval(490.75))

        model.skipFocus(workMinutes: 2, restMinutes: 1, now: now.addingTimeInterval(120))
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertEqual(center.pending[FocusNotifications.identifier]?.content.title, "休息结束")
        model.cancel(now: now.addingTimeInterval(121))
        await model.waitForPendingWrites()
        XCTAssertEqual(Set(center.pending.keys), [todo])

        model.start(phase: .work, minutes: 1, now: now)
        await model.waitForPendingWrites()
        await notifications.update?.value
        model.reconcile(now: now.addingTimeInterval(60))
        await model.waitForPendingWrites()
        XCTAssertEqual(Set(center.pending.keys), [todo])
        XCTAssertEqual(model.completedPhase, .work)

        model.start(phase: .rest, minutes: 1, now: now)
        await model.waitForPendingWrites()
        await notifications.update?.value
        model.stopFocus(now: now.addingTimeInterval(15))
        await model.waitForPendingWrites()
        XCTAssertEqual(Set(center.pending.keys), [todo])
    }

    func testPausingDuringInFlightAddRemovesLateNotification() async {
        let now = Date.now
        let center = FocusNotificationTestCenter()
        let notifications = FocusNotifications(center: center, updates: TaskReminderUpdateQueue(), now: { now })
        let model = LocalPlanner(defaults: defaults(), now: now, focusNotifications: notifications)
        await model.waitUntilRestored()
        let addStarted = expectation(description: "Notification add has started")
        center.onAdd = { addStarted.fulfill() }

        model.start(phase: .rest, minutes: 1, now: now)
        await model.waitForPendingWrites()
        let update = notifications.update
        await fulfillment(of: [addStarted], timeout: 3)
        model.pause(now: now.addingTimeInterval(20))
        await model.waitForPendingWrites()
        center.finishAdd?.resume()
        await update?.value
        XCTAssertNil(center.pending[FocusNotifications.identifier])
        XCTAssertEqual(model.remaining(now: now.addingTimeInterval(100)), 40)
    }

    func testDeniedPermissionAndSystemAddFailureKeepTimerRunning() async {
        let now = Date.now
        let center = FocusNotificationTestCenter()
        center.authorization = .denied
        let notifications = FocusNotifications(center: center, updates: TaskReminderUpdateQueue(), now: { now })
        let model = LocalPlanner(defaults: defaults(), now: now, focusNotifications: notifications)
        await model.waitUntilRestored()
        model.start(phase: .work, minutes: 1, now: now)
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertEqual(center.permissionRequests, 0)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertEqual(model.remaining(now: now), 60)

        model.pause(now: now.addingTimeInterval(20))
        center.authorization = .authorized
        center.addFails = true
        model.resume(now: now.addingTimeInterval(30))
        await model.waitForPendingWrites()
        await notifications.update?.value
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertEqual(model.remaining(now: now.addingTimeInterval(30)), 40)
        model.reconcile(now: now.addingTimeInterval(70))
        XCTAssertEqual(model.records.count, 1)
    }
}

@MainActor
private final class FocusNotificationTestCenter: FocusNotificationCenter {
    var authorization: UNAuthorizationStatus = .authorized
    var permissionRequests = 0
    var pending: [String: UNNotificationRequest] = [:]
    var addFails = false
    var onAdd: (() -> Void)?
    var finishAdd: CheckedContinuation<Void, Never>?

    func focusAuthorizationStatus() async -> UNAuthorizationStatus { authorization }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        permissionRequests += 1
        authorization = .authorized
        return true
    }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(pending.values) }
    func add(_ request: UNNotificationRequest) async throws {
        if addFails { throw CocoaError(.fileWriteUnknown) }
        if let onAdd {
            await withCheckedContinuation { continuation in
                finishAdd = continuation
                onAdd()
            }
        }
        pending[request.identifier] = request
    }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        for identifier in identifiers { pending[identifier] = nil }
    }
}
