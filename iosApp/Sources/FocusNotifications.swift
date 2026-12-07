import Foundation
import UserNotifications

@MainActor
protocol FocusNotificationCenter: AnyObject {
    func focusAuthorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: FocusNotificationCenter {
    func focusAuthorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}

@MainActor
final class FocusNotifications {
    static let identifier = "upcpocket.focus.phase-complete"
    static let live = FocusNotifications(center: UNUserNotificationCenter.current(), updates: TaskReminders.updates)

    private let center: any FocusNotificationCenter
    private let updates: TaskReminderUpdateQueue
    private let now: () -> Date
    private var revision = 0
    private(set) var update: Task<Void, Never>?

    init(center: any FocusNotificationCenter, updates: TaskReminderUpdateQueue, now: @escaping () -> Date = { .now }) {
        self.center = center
        self.updates = updates
        self.now = now
    }

    func synchronize(_ timer: FocusTimer?, requestPermission: Bool = false, restoring: Bool = false) {
        revision &+= 1
        let expectedRevision = revision
        if !restoring || timer?.deadline == nil { removePending() }
        guard let timer, let deadline = timer.deadline else {
            update = nil
            return
        }
        let fireDate = Date(timeIntervalSince1970: ceil(deadline.timeIntervalSince1970))
        update = Task {
            let authorization = await center.focusAuthorizationStatus()
            guard expectedRevision == revision,
                  await isAuthorized(authorization, requestPermission: requestPermission),
                  expectedRevision == revision else { return }
            // Use the same queue as to-do reminders so neither writer can claim the final system slot twice.
            await updates.serialize {
                guard expectedRevision == self.revision else { return }
                let pending = await self.center.pendingNotificationRequests()
                guard expectedRevision == self.revision, deadline > self.now() else { return }
                let existing = pending.first { $0.identifier == Self.identifier }
                let title = timer.phase == .work ? "本轮专注完成" : "休息结束"
                if existing?.trigger?.calendarFireDate == fireDate && existing?.content.title == title { return }
                guard existing != nil || pending.count < TaskReminders.pendingLimit else { return }

                let content = UNMutableNotificationContent()
                content.title = title
                content.body = "打开 UPC Pocket 查看专注计时。"
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger.oneShot(at: fireDate)
                try? await self.center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
                if expectedRevision != self.revision { self.removePending() }
            }.value
        }
    }

    private func isAuthorized(_ status: UNAuthorizationStatus, requestPermission: Bool) async -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined where requestPermission:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
        default:
            return false
        }
    }

    private func removePending() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }
}
