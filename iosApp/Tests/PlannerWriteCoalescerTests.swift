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
