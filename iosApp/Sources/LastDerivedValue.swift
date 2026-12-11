import Foundation

// Views observe their inputs and reuse the corresponding derived value on the main actor.
@MainActor
final class LastDerivedValue<Key: Equatable, Value> {
    private var cached: (key: Key, value: Value)?

    func value(for key: Key, make: () -> Value) -> Value {
        if let cached, cached.key == key { return cached.value }
        let value = make()
        cached = (key, value)
        return value
    }
}

final class BoundedCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var values: [Key: Value] = [:]

    init(limit: Int) { self.limit = limit }

    subscript(key: Key) -> Value? {
        get { lock.withLock { values[key] } }
        set {
            lock.withLock {
                if newValue != nil, values[key] == nil, values.count >= limit {
                    values.removeAll(keepingCapacity: true)
                }
                values[key] = newValue
            }
        }
    }
}
