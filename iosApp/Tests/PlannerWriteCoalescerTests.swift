import Dispatch
import XCTest
@testable import UPCPocket

final class PlannerWriteCoalescerTests: XCTestCase {
    func testKeepsInFlightWriteAndRunsOnlyLatestQueuedWriteBeforeBarrier() {
        let queue = DispatchSerialQueue(label: "PlannerWriteCoalescerTests")
        let writer = PlannerWriteCoalescer(queue: queue)
        let firstStarted = expectation(description: "first write started")
        let releaseFirst = DispatchSemaphore(value: 0)
        let latestFinished = expectation(description: "latest write finished")
        let barrierPassed = expectation(description: "flush barrier passed")

        writer.submit {
            firstStarted.fulfill()
            releaseFirst.wait()
        }
        wait(for: [firstStarted], timeout: 3)

        writer.submit { XCTFail("Superseded write executed") }
        writer.submit { latestFinished.fulfill() }
        queue.async { barrierPassed.fulfill() }
        releaseFirst.signal()

        wait(for: [latestFinished, barrierPassed], timeout: 3, enforceOrder: true)
    }
}

@MainActor
final class PlannerQueuedSaveTests: XCTestCase {
    private func planner(at file: URL) async throws -> LocalPlanner {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "QueuedPlanner.\(UUID())"))
        let model = LocalPlanner(defaults: defaults, storageURL: file, backgroundFileStorage: true)
        let ready = await model.flushPendingWrites()
        XCTAssertTrue(ready)
        return model
    }

    private func snapshot(at url: URL) throws -> PlannerSnapshot {
        try JSONDecoder().decode(PlannerSnapshot.self, from: Data(contentsOf: url))
    }

    func testBurstPublishesLatestSnapshotAtFirstQueuedWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("planner.json")
        let observed = root.appendingPathComponent("observed.json")
        let model = try await planner(at: file)
        let release = DispatchSemaphore(value: 0)
        PlannerStorage.queue.async { _ = release.wait(timeout: .now() + 5) }
        let id = try XCTUnwrap(model.saveItem(title: "初稿", scheduledAt: nil))
        // Observe the first queue position, before any additional writes could run.
        PlannerStorage.queue.async {
            do { try FileManager.default.moveItem(at: file, to: observed) }
            catch { XCTFail("Missing queued snapshot: \(error)") }
        }
        for n in 1...11 {
            XCTAssertEqual(model.saveItem(id: id, title: "第\(n)版", scheduledAt: nil), id)
        }
        XCTAssertFalse(model.hasSavedAgenda)
        release.signal()
        let saved = await model.flushPendingWrites()
        XCTAssertTrue(saved)
        XCTAssertEqual(try snapshot(at: observed).items.map(\.title), ["第11版"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "A redundant write recreated the file")
        XCTAssertEqual(model.savedItemsRevision, model.itemsRevision)
    }

    func testOlderFailureCannotLockOutNewerSuccessfulEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("planner.json")
        let model = try await planner(at: file)
        try Data().write(to: root)
        let id = try XCTUnwrap(model.saveItem(title: "旧版", scheduledAt: nil))
        // Finish the failing I/O without yielding to its main-actor callback.
        try PlannerStorage.queue.sync { try FileManager.default.removeItem(at: root) }
        XCTAssertEqual(model.saveItem(id: id, title: "新版", scheduledAt: nil), id)
        let saved = await model.flushPendingWrites()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.isWriting)
        XCTAssertNil(model.storageIssue)
        XCTAssertEqual(try snapshot(at: file).items, model.allItems)
        XCTAssertEqual(model.allItems.map(\.title), ["新版"])
    }

    func testLastQueuedFailureDefersWidgetUntilRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let blocked = root.appendingPathComponent("data")
        let file = blocked.appendingPathComponent("planner.json")
        let widget = root.appendingPathComponent("widget.json")
        let bridge = TodoWidgetBridge(fileURL: widget, reloadWidgets: {})
        let model = try await planner(at: file)
        let id = try XCTUnwrap(model.saveItem(title: "已写入", scheduledAt: nil))
        _ = await model.flushPendingWrites()
        await bridge.sync(planner: model)
        let previous = try Data(contentsOf: widget)
        try FileManager.default.removeItem(at: blocked)
        try Data().write(to: blocked)
        let release = DispatchSemaphore(value: 0)
        PlannerStorage.queue.async { _ = release.wait(timeout: .now() + 5) }
        for title in ["第二版", "最终版"] {
            XCTAssertEqual(model.saveItem(id: id, title: title, scheduledAt: nil), id)
        }
        release.signal()
        let saved = await model.flushPendingWrites()
        XCTAssertFalse(saved)
        XCTAssertTrue(model.canRetrySave)
        XCTAssertFalse(model.hasSavedAgenda)
        let result = await bridge.sync(planner: model, force: true)
        XCTAssertEqual(result, .deferred)
        XCTAssertEqual(try Data(contentsOf: widget), previous)
        try FileManager.default.removeItem(at: blocked)
        model.retrySave()
        let retried = await model.flushPendingWrites()
        XCTAssertTrue(retried)
        await bridge.sync(planner: model)
        XCTAssertEqual(TodoWidgetStore(fileURL: widget).load()?.tasks.first?.title, "最终版")
        XCTAssertEqual(try snapshot(at: file).items, model.allItems)
    }

    func testBackgroundFlushIncludesAnEditQueuedAfterItsBarrier() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("planner.json")
        let model = try await planner(at: file)
        let id = try XCTUnwrap(model.saveItem(title: "进入后台前", scheduledAt: nil))
        let release = DispatchSemaphore(value: 0)
        PlannerStorage.queue.async { _ = release.wait(timeout: .now() + 5) }
        // This task runs only once flush has suspended with its first barrier enqueued.
        Task { @MainActor in
            XCTAssertEqual(model.saveItem(id: id, title: "离开前的编辑", scheduledAt: nil), id)
            release.signal()
        }
        let saved = await model.flushPendingWrites()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.isWriting)
        XCTAssertTrue(model.hasSavedAgenda)
        let reopened = try await planner(at: file)
        XCTAssertEqual(reopened.allItems.map(\.title), ["离开前的编辑"])
        XCTAssertEqual(reopened.allItems, model.allItems)
    }
}
