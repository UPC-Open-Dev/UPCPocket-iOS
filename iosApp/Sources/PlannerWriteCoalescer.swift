import Dispatch
import Foundation

/// Keeps one queued write per planner in addition to any write already executing.
final class PlannerWriteCoalescer: @unchecked Sendable {
    private let queue: DispatchSerialQueue
    private let lock = NSLock()
    private var pending: (@Sendable () -> Void)?

    init(queue: DispatchSerialQueue) {
        self.queue = queue
    }

    func submit(_ write: @escaping @Sendable () -> Void) {
        lock.withLock {
            let needsScheduling = pending == nil
            pending = write
            if needsScheduling {
                queue.async { [self] in
                    let next = lock.withLock {
                        let next = pending
                        pending = nil
                        return next
                    }
                    next?()
                }
            }
        }
    }
}
