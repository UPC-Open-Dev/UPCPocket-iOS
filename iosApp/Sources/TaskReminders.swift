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

@MainActor
enum TaskReminders {
    private static let center = UNUserNotificationCenter.current()
    private static let presenter = TaskReminderPresenter()
    private static var lastUpdate: Task<Bool, Never>?
    private static let prefix = "upcpocket.task.active."

    static func installPresenter() {
        center.delegate = presenter
    }

    /// Serializes updates so a delayed edit cannot recreate a reminder after deletion.
    @discardableResult
    static func refresh(items: [PlannerItem], requestPermission: Bool = false) -> Task<Bool, Never> {
        let now = Date.now
        let reminders = items.compactMap { TaskReminder.from($0, now: now) }.sorted { $0.fireDate < $1.fireDate }
        let deliveredToKeep = Set(items.compactMap { item -> String? in
            guard !item.isCompleted, let date = item.reminderAt, date <= now else { return nil }
            return prefix + item.id.uuidString
        })
        let previous = lastUpdate
        let update = Task {
            _ = await previous?.value
            return await synchronize(reminders, deliveredToKeep: deliveredToKeep, requestPermission: requestPermission)
        }
        lastUpdate = update
        return update
    }

    private static func synchronize(
        _ reminders: [TaskReminder], deliveredToKeep: Set<String>, requestPermission: Bool
    ) async -> Bool {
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
        let capacity = max(0, 64 - existing.filter { !$0.identifier.hasPrefix(prefix) }.count)
        let scheduled = authorized ? Array(reminders.prefix(capacity)) : []
        let dates = Dictionary(uniqueKeysWithValues: scheduled.map { (prefix + $0.id.uuidString, $0.fireDate) })
        var matching = Set<String>()
        var obsolete: [String] = []
        for request in existing where request.identifier.hasPrefix(prefix) {
            if let time = dates[request.identifier], request.trigger?.calendarFireDate == time {
                matching.insert(request.identifier)
            } else {
                obsolete.append(request.identifier)
            }
        }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.compactMap {
            let id = $0.request.identifier
            return id.hasPrefix(prefix) && !deliveredToKeep.contains(id) ? id : nil
        })

        var allScheduled = authorized && scheduled.count == reminders.count
        for (id, time) in dates where !matching.contains(id) {
            guard time > .now else { allScheduled = false; continue }
            let content = UNMutableNotificationContent()
            content.title = "待办提醒"
            content.body = "打开 UPCPocket 查看待办。"
            content.sound = .default
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            } catch {
                allScheduled = false
            }
        }
        return allScheduled
    }
}

private final class TaskReminderPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

private extension UNNotificationTrigger {
    var calendarFireDate: Date? { (self as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
}
