import XCTest
@testable import UPCPocket

@MainActor
final class FocusTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "FocusTests.\(UUID())")! }
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testPauseResumeAndCompletionAcrossRestartIsRecordedOnce() {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        model.start(phase: .work, minutes: 2, now: start)
        model.pause(now: start.addingTimeInterval(30))
        let paused = LocalPlanner(defaults: store, now: start.addingTimeInterval(500))
        XCTAssertEqual(paused.remaining(now: start.addingTimeInterval(500)), 90)
        paused.resume(now: start.addingTimeInterval(500))
        let completed = LocalPlanner(defaults: store, now: start.addingTimeInterval(600))
        XCTAssertNil(completed.timer)
        XCTAssertEqual(completed.completedPhase, .work)
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.rest.rawValue)
        XCTAssertEqual(completed.records.count, 1)
        XCTAssertEqual(completed.records[0].finishedAt, start.addingTimeInterval(590))
        XCTAssertEqual(completed.records[0].minutes, 2)
        store.set(FocusPhase.work.rawValue, forKey: "focus.nextPhase")
        XCTAssertEqual(LocalPlanner(defaults: store, now: start.addingTimeInterval(700)).records.count, 1)
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.work.rawValue)
    }

    func testFractionalPauseDoesNotExtendDeadline() {
        let model = LocalPlanner(defaults: defaults(), now: start)
        model.start(phase: .work, minutes: 1, now: start)
        model.pause(now: start.addingTimeInterval(0.25))
        XCTAssertEqual(model.timer!.pausedSeconds!, 59.75, accuracy: 0.0001)
        model.resume(now: start.addingTimeInterval(10))
        XCTAssertEqual(model.timer!.deadline!.timeIntervalSince(start), 69.75, accuracy: 0.0001)
    }

    func testRestCancelAndInvalidDurationDoNotCreateWorkRecords() {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
        model.start(phase: .work, minutes: 0, now: start)
        XCTAssertNil(model.timer)
        model.start(phase: .rest, minutes: 1, now: start)
        model.reconcile(now: start.addingTimeInterval(60))
        XCTAssertTrue(model.records.isEmpty)
        XCTAssertEqual(model.completedPhase, .rest)
        XCTAssertEqual(store.string(forKey: "focus.nextPhase"), FocusPhase.work.rawValue)
        model.start(phase: .work, minutes: 1, now: start)
        XCTAssertNil(model.completedPhase)
        model.cancel(now: start.addingTimeInterval(30))
        XCTAssertNil(model.timer)
        XCTAssertTrue(model.records.isEmpty)
    }

    func testCompletionUsesShanghaiDeadlineDay() {
        let date = ISO8601DateFormatter().date(from: "2025-08-31T15:59:30Z")!
        let model = LocalPlanner(defaults: defaults(), now: date)
        model.start(phase: .work, minutes: 1, now: date)
        model.reconcile(now: date.addingTimeInterval(120))
        XCTAssertEqual(model.focusedMinutes(on: "2025-08-31"), 0)
        XCTAssertEqual(model.focusedMinutes(on: "2025-09-01"), 1)
    }

    func testExtendPauseSkipAndStopPreserveElapsedAndTag() {
        let store = defaults()
        let model = LocalPlanner(defaults: store, now: start)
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
        let restored = LocalPlanner(defaults: store, now: start.addingTimeInterval(510))
        XCTAssertEqual(restored.timer?.phase, .rest)
        restored.skipFocus(workMinutes: 2, restMinutes: 5, now: start.addingTimeInterval(520))
        XCTAssertEqual(restored.timer?.phase, .work)
        restored.stopFocus(now: start.addingTimeInterval(590))
        XCTAssertNil(restored.timer)
        XCTAssertEqual(restored.records.map(\.minutes), [1, 1])
        XCTAssertEqual(restored.records.last?.tagName, "自习测试")
        restored.stopFocus(now: start.addingTimeInterval(600))
        XCTAssertEqual(LocalPlanner(defaults: store, now: start.addingTimeInterval(600)).records.count, 2)
    }

    func testSkippingRestRetainsTheTagSelectedWhenItStarted() {
        let model = LocalPlanner(defaults: defaults(), now: start)
        XCTAssertTrue(model.createTag("初始标签"))
        model.start(phase: .rest, minutes: 5, now: start)
        XCTAssertTrue(model.createTag("后来选择"))
        model.skipFocus(workMinutes: 2, restMinutes: 5, now: start.addingTimeInterval(1))
        XCTAssertEqual(model.timer?.tagName, "初始标签")
        model.stopFocus(now: start.addingTimeInterval(70))
        XCTAssertEqual(model.records.first?.tagName, "初始标签")
    }

    func testSkipAndExtendAfterDeadlineDoNotDuplicateCompletion() {
        let model = LocalPlanner(defaults: defaults(), now: start)
        model.start(phase: .work, minutes: 1, now: start)
        model.skipFocus(workMinutes: 25, restMinutes: 5, now: start.addingTimeInterval(60))
        XCTAssertNil(model.timer)
        XCTAssertEqual(model.records.map(\.minutes), [1])
        model.extendFocus(now: start.addingTimeInterval(61))
        XCTAssertEqual(model.records.count, 1)
    }
}
