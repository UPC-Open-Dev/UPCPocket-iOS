import Foundation
import Observation

struct PlannerItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var isCompleted = false
    var scheduledAt: Date?
    var reminderAt: Date?
}

struct FocusRecord: Identifiable, Codable, Equatable {
    var id = UUID()
    var finishedAt: Date
    var minutes: Int
    var tagName: String? = nil
}

struct FocusTag: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var archived = false
}

enum FocusPhase: String, Codable, CaseIterable {
    case work, rest
    var label: String { self == .work ? "专注" : "休息" }
}

struct FocusTimer: Codable, Equatable {
    var phase: FocusPhase
    var minutes: Int
    var deadline: Date?
    var pausedSeconds: TimeInterval?
    var tagName: String? = nil
}

private struct PlannerSnapshot: Codable {
    var items: [PlannerItem] = []
    var records: [FocusRecord] = []
    var timer: FocusTimer?
    var tags: [FocusTag]? = nil
    var selectedTagID: UUID? = nil
}

enum ReminderReopenResult {
    static func shouldShowFailure(item: PlannerItem?, id: UUID, reminder: Date, scheduled: Set<UUID>) -> Bool {
        guard let item, item.id == id, !item.isCompleted, item.reminderAt == reminder else { return false }
        return !scheduled.contains(id)
    }
}

struct ReminderReopenFailure: Identifiable {
    let id: UUID
    let title: String
}

@MainActor @Observable final class LocalPlanner {
    private let defaults: UserDefaults
    private let key: String
    private(set) var allItems: [PlannerItem]
    private(set) var records: [FocusRecord]
    private(set) var timer: FocusTimer?
    private(set) var tags: [FocusTag]
    private(set) var selectedTagID: UUID?
    private(set) var completedPhase: FocusPhase?
    private(set) var storageIssue: String?
    private var reminderAttempts: [UUID: UUID] = [:]
    private(set) var reminderFailures: [ReminderReopenFailure] = []

    init(defaults: UserDefaults = .standard, key: String = "localPlanner.v1", now: Date = .now) {
        self.defaults = defaults
        self.key = key
        var snapshot = PlannerSnapshot()
        if let data = defaults.data(forKey: key) {
            if let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: data) {
                snapshot = decoded
            } else {
                storageIssue = "本机数据无法读取，暂时不能修改。"
            }
        }
        allItems = snapshot.items
        records = snapshot.records
        timer = snapshot.timer
        tags = snapshot.tags ?? ["听课", "自习", "背单词", "写代码"].map { FocusTag(name: $0) }
        selectedTagID = snapshot.selectedTagID
        reconcile(now: now)
    }

    func items(on day: String) -> [PlannerItem] {
        allItems.filter { $0.scheduledAt.map { CampusClock.day($0) == day } ?? false }
            .sorted { ($0.scheduledAt ?? .distantFuture) < ($1.scheduledAt ?? .distantFuture) }
    }

    func overdueItems(before day: String) -> [PlannerItem] {
        allItems.filter { item in
            !item.isCompleted && (item.scheduledAt.map { CampusClock.day($0) < day } ?? false)
        }
        .sorted { ($0.scheduledAt ?? .distantPast) > ($1.scheduledAt ?? .distantPast) }
    }

    var unscheduledItems: [PlannerItem] { allItems.filter { $0.scheduledAt == nil } }
    func focusedMinutes(on day: String) -> Int {
        records.filter { CampusClock.day($0.finishedAt) == day }.reduce(0) { $0 + $1.minutes }
    }

    @discardableResult
    func saveItem(id: UUID? = nil, title: String, scheduledAt: Date?, reminderAt: Date? = nil) -> UUID? {
        guard storageIssue == nil else { return nil }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let savedID: UUID
        if let id {
            guard let index = allItems.firstIndex(where: { $0.id == id }) else { return nil }
            if allItems[index].reminderAt != reminderAt {
                invalidateReminderResult(id)
            }
            allItems[index].title = clean
            allItems[index].scheduledAt = scheduledAt
            allItems[index].reminderAt = reminderAt
            savedID = id
        } else {
            let item = PlannerItem(title: clean, scheduledAt: scheduledAt, reminderAt: reminderAt)
            allItems.append(item)
            savedID = item.id
        }
        persist()
        return storageIssue == nil ? savedID : nil
    }
    func toggleItem(_ id: UUID) {
        guard storageIssue == nil, let index = allItems.firstIndex(where: { $0.id == id }) else { return }
        invalidateReminderResult(id)
        allItems[index].isCompleted.toggle()
        persist()
    }
    func deleteItem(_ id: UUID) {
        guard storageIssue == nil else { return }
        invalidateReminderResult(id)
        allItems.removeAll { $0.id == id }
        persist()
    }
    private func invalidateReminderResult(_ id: UUID) {
        reminderAttempts[id] = nil
        reminderFailures.removeAll { $0.id == id }
    }

    func dismissReminderFailure(_ id: UUID) {
        reminderFailures.removeAll { $0.id == id }
    }

    @discardableResult
    func trackReopenedReminder(id: UUID, reminder: Date, update: Task<Set<UUID>, Never>) -> Task<Void, Never> {
        let attempt = UUID()
        reminderAttempts[id] = attempt
        return Task {
            let scheduled = await update.value
            guard reminderAttempts[id] == attempt else { return }
            reminderAttempts[id] = nil
            let current = allItems.first { $0.id == id }
            if ReminderReopenResult.shouldShowFailure(item: current, id: id, reminder: reminder, scheduled: scheduled),
               let current {
                reminderFailures.append(ReminderReopenFailure(id: id, title: current.title))
            }
        }
    }

    var activeTags: [FocusTag] { tags.filter { !$0.archived } }
    var selectedTagName: String? { activeTags.first { $0.id == selectedTagID }?.name }

    @discardableResult
    func createTag(_ name: String) -> Bool {
        guard storageIssue == nil else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if let index = tags.firstIndex(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            tags[index].archived = false
            selectedTagID = tags[index].id
        } else {
            let tag = FocusTag(name: clean)
            tags.append(tag)
            selectedTagID = tag.id
        }
        persist()
        return storageIssue == nil
    }

    @discardableResult
    func renameTag(_ id: UUID, name: String) -> Bool {
        guard storageIssue == nil, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !tags.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else { return false }
        tags[index].name = clean
        persist()
        return storageIssue == nil
    }

    func archiveTag(_ id: UUID) {
        guard storageIssue == nil, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return }
        tags[index].archived = true
        if selectedTagID == id { selectedTagID = nil }
        persist()
    }

    func selectTag(_ id: UUID?) {
        guard storageIssue == nil, id == nil || activeTags.contains(where: { $0.id == id }) else { return }
        selectedTagID = id
        persist()
    }

    @discardableResult
    func addManualFocus(minutes: Int, daysBack: Int, now: Date = .now) -> Bool {
        guard storageIssue == nil, (1...9999).contains(minutes), (0...2).contains(daysBack),
              let date = CampusClock.calendar.date(byAdding: .day, value: -daysBack, to: now) else { return false }
        records.append(FocusRecord(finishedAt: date, minutes: minutes, tagName: selectedTagName))
        persist()
        return storageIssue == nil
    }

    func start(phase: FocusPhase, minutes: Int, now: Date = .now) {
        guard storageIssue == nil, timer == nil, (1...180).contains(minutes) else { return }
        completedPhase = nil
        timer = FocusTimer(phase: phase, minutes: minutes, deadline: now.addingTimeInterval(Double(minutes * 60)), pausedSeconds: nil, tagName: phase == .work ? selectedTagName : nil)
        persist()
    }
    func remaining(now: Date = .now) -> Int {
        guard let timer else { return 0 }
        return max(0, Int(ceil(timer.pausedSeconds ?? timer.deadline?.timeIntervalSince(now) ?? 0)))
    }
    func pause(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, var current = timer, let deadline = current.deadline else { return }
        current.pausedSeconds = max(0, deadline.timeIntervalSince(now))
        current.deadline = nil
        timer = current
        persist()
    }
    func resume(now: Date = .now) {
        guard storageIssue == nil, var current = timer, let seconds = current.pausedSeconds else { return }
        current.deadline = now.addingTimeInterval(seconds)
        current.pausedSeconds = nil
        timer = current
        persist()
    }
    func cancel(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, timer != nil else { return }
        timer = nil
        persist()
    }
    func reconcile(now: Date = .now) {
        guard storageIssue == nil, let current = timer, let deadline = current.deadline, deadline <= now else { return }
        if current.phase == .work {
            records.append(FocusRecord(finishedAt: deadline, minutes: current.minutes, tagName: current.tagName))
        }
        completedPhase = current.phase
        timer = nil
        persist()
    }
    private func persist() {
        guard storageIssue == nil else { return }
        do {
            let data = try JSONEncoder().encode(PlannerSnapshot(items: allItems, records: records, timer: timer, tags: tags, selectedTagID: selectedTagID))
            defaults.set(data, forKey: key)
        } catch {
            storageIssue = "本机数据无法保存，请重新打开应用后重试。"
        }
    }
}
