import Foundation
import UserNotifications

struct TaskReminder: Equatable, Sendable {
    let id: UUID
    let time: Date

    var fireDate: Date {
        Date(timeIntervalSince1970: floor(time.timeIntervalSince1970))
    }

    static func from(_ item: PlannerItem, now: Date) -> Self? {
        guard !item.isCompleted, let time = item.reminderAt else { return nil }
        let reminder = Self(id: item.id, time: time)
        return reminder.fireDate > now ? reminder : nil
    }
}

struct TaskReminderPlan {
    let matching: Set<String>
    let obsolete: [String]
    let toAdd: [TaskReminder]

    static func make(
        reminders: [TaskReminder], existing: [String: Date?], capacity: Int,
        prefix: String, preferredID: UUID?
    ) -> Self {
        let dates = Dictionary(reminders.map { (prefix + $0.id.uuidString, $0.fireDate) }, uniquingKeysWith: { first, _ in first })
        let matching = Set(existing.compactMap { id, date in
            dates[id] != nil && dates[id] == date ? id : nil
        })
        let obsolete = existing.keys.filter { !matching.contains($0) }
        var candidates = reminders.filter { !matching.contains(prefix + $0.id.uuidString) }
        if let preferredID, let index = candidates.firstIndex(where: { $0.id == preferredID }) {
            let preferred = candidates.remove(at: index)
            candidates.insert(preferred, at: 0)
        }
        return Self(matching: matching, obsolete: obsolete,
                    toAdd: Array(candidates.prefix(max(0, capacity - matching.count))))
    }
}

@MainActor
final class TaskReminderUpdateQueue {
    private var lastUpdate: (id: UUID, task: Task<Set<UUID>, Never>)?
    private var tail: Task<Void, Never>?

    func enqueue(_ operation: @escaping @MainActor () async -> Set<UUID>) -> Task<Set<UUID>, Never> {
        let update = serialize(operation)
        lastUpdate = (UUID(), update)
        return update
    }

    func serialize<Value>(_ operation: @escaping @MainActor () async -> Value) -> Task<Value, Never> {
        let previous = tail
        let update = Task {
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await update.value }
        return update
    }

    func settledSchedule() async -> Set<UUID> {
        while let current = lastUpdate {
            let result = await current.task.value
            if lastUpdate?.id == current.id { return result }
        }
        return []
    }
}

@MainActor
enum TaskReminders {
    private static let center = UNUserNotificationCenter.current()
    private static let presenter = TaskReminderPresenter()
    static let updates = TaskReminderUpdateQueue()
    static let pendingLimit = 64
    private static let prefix = "upcpocket.task.active."

    static func installPresenter() {
        center.delegate = presenter
    }

    /// Serializes updates so a delayed edit cannot recreate a reminder after deletion.
    @discardableResult
    static func refresh(items: [PlannerItem], requestPermission: Bool = false, preferredID: UUID? = nil) -> Task<Set<UUID>, Never> {
        let now = Date.now
        let reminders = items.compactMap { TaskReminder.from($0, now: now) }.sorted { $0.fireDate < $1.fireDate }
        let deliveredToKeep = Set(items.compactMap { item -> String? in
            guard !item.isCompleted, let date = item.reminderAt, date <= now else { return nil }
            return prefix + item.id.uuidString
        })
        return updates.enqueue {
            await synchronize(reminders, deliveredToKeep: deliveredToKeep, requestPermission: requestPermission, preferredID: preferredID)
        }
    }

    static func settledSchedule() async -> Set<UUID> {
        await updates.settledSchedule()
    }

    private static func synchronize(
        _ reminders: [TaskReminder], deliveredToKeep: Set<String>, requestPermission: Bool, preferredID: UUID?
    ) async -> Set<UUID> {
        let settings = await center.notificationSettings()
        let authorized: Bool
        switch settings.authorizationStatus {
        case .notDetermined:
            authorized = requestPermission && !reminders.isEmpty
                ? (try? await center.requestAuthorization(options: [.alert, .sound])) == true
                : false
        case .authorized, .provisional, .ephemeral:
            authorized = true
        default:
            authorized = false
        }

        let existing = await center.pendingNotificationRequests()
        let capacity = max(0, pendingLimit - existing.filter { !$0.identifier.hasPrefix(prefix) }.count)
        let taskRequests = existing.filter { $0.identifier.hasPrefix(prefix) }
        let existingDates = Dictionary(taskRequests.map { ($0.identifier, $0.trigger?.calendarFireDate) }, uniquingKeysWith: { first, _ in first })
        let plan = TaskReminderPlan.make(reminders: authorized ? reminders : [], existing: existingDates, capacity: capacity,
                                         prefix: prefix, preferredID: preferredID)
        center.removePendingNotificationRequests(withIdentifiers: plan.obsolete)
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.compactMap {
            let id = $0.request.identifier
            return id.hasPrefix(prefix) && !deliveredToKeep.contains(id) ? id : nil
        })

        var scheduled = Set(reminders.filter { plan.matching.contains(prefix + $0.id.uuidString) }.map(\.id))
        guard authorized else { return [] }
        for reminder in plan.toAdd {
            let id = prefix + reminder.id.uuidString
            let time = reminder.fireDate
            guard time > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "待办提醒"
            content.body = "打开 UPCPocket 查看待办。"
            content.sound = .default
            do {
                let trigger = UNCalendarNotificationTrigger.oneShot(at: time)
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                scheduled.insert(reminder.id)
            } catch {
                continue
            }
        }
        return scheduled
    }
}

private final class TaskReminderPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

extension UNCalendarNotificationTrigger {
    static func oneShot(at date: Date) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.timeZone = calendar.timeZone
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }
}

extension UNNotificationTrigger {
    var calendarFireDate: Date? { (self as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
}
