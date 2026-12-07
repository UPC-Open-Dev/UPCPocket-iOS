import Foundation
import Observation

enum PlannerImportance: String, Codable, CaseIterable {
    case high, normal, low
    var title: String {
        switch self {
        case .high: "高"
        case .normal: "普通"
        case .low: "低"
        }
    }
    fileprivate var rank: Int {
        switch self {
        case .high: 0
        case .normal: 1
        case .low: 2
        }
    }
}

enum PlannerTodoSortMode: String, Codable, CaseIterable {
    case date, importance, manual
    var title: String {
        switch self {
        case .date: "日期"
        case .importance: "重要度"
        case .manual: "手动"
        }
    }
}

enum PlannerTodoMove { case up, down }

struct PlannerTodoDetails: Codable, Equatable {
    var dueAt: Date? = nil
    var importance: PlannerImportance = .normal
}

struct PlannerItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var isCompleted = false
    var scheduledAt: Date?
    var reminderAt: Date?
    var todo: PlannerTodoDetails? = nil
    var createdAt: Date? = nil
    var completedAt: Date? = nil
    // Older snapshots only have scheduledAt. A missing end keeps the original point-in-time behavior.
    var scheduledEndAt: Date? = nil

    func scheduleLabel(on day: String) -> String? {
        guard let start = scheduledAt else { return nil }
        let startDay = CampusClock.day(start)
        let startTime = CampusClock.clockLabel(start)
        guard let end = scheduledEndAt else {
            return startDay == day ? startTime : "\(CampusClock.shortDate(startDay)) \(startTime)"
        }
        let endDay = CampusClock.day(end)
        let endTime = CampusClock.clockLabel(end)
        if startDay == day, endDay == day {
            return "\(startTime)–\(endTime)"
        }
        let spansYears = startDay.prefix(4) != endDay.prefix(4)
        let startDate = spansYears ? startDay : CampusClock.shortDate(startDay)
        let endDate = spansYears ? endDay : CampusClock.shortDate(endDay)
        return "\(startDate) \(startTime) – \(endDate) \(endTime)"
    }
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
    var todoSortMode: PlannerTodoSortMode? = nil
    var manualOrder: [UUID]? = nil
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
    let reminder: Date
}

@MainActor @Observable final class LocalPlanner {
    private let defaults: UserDefaults
    private let key: String
    private let storageURL: URL?
    private let focusNotifications: FocusNotifications?
    private(set) var allItems: [PlannerItem]
    private(set) var records: [FocusRecord]
    private(set) var timer: FocusTimer?
    private(set) var tags: [FocusTag]
    private(set) var selectedTagID: UUID?
    private(set) var todoSortMode: PlannerTodoSortMode
    private var manualOrder: [UUID]?
    private(set) var completedPhase: FocusPhase?
    private(set) var storageIssue: String?
    private(set) var revision = 0
    private var reminderAttempts: [UUID: UUID] = [:]
    private(set) var reminderFailures: [ReminderReopenFailure] = []

    init(defaults: UserDefaults = .standard, key: String = "localPlanner.v1", storageURL: URL? = nil,
         now: Date = .now, focusNotifications: FocusNotifications? = nil) {
        self.defaults = defaults
        self.key = key
        let resolvedStorageURL = storageURL ?? (defaults === UserDefaults.standard
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("UPCPocketPlanner", isDirectory: true)
                .appendingPathComponent("local-planner-v1.json", isDirectory: false)
            : nil)
        self.storageURL = resolvedStorageURL
        self.focusNotifications = focusNotifications
        var snapshot = PlannerSnapshot()
        if let resolvedStorageURL {
            let parent = resolvedStorageURL.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: resolvedStorageURL.path) {
                Self.excludeFromBackup(parent)
                Self.protectFileAndExcludeFromBackup(resolvedStorageURL)
                if let data = try? Data(contentsOf: resolvedStorageURL),
                   let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: data) {
                    snapshot = decoded
                    defaults.removeObject(forKey: key)
                } else {
                    storageIssue = "本机数据无法读取，暂时不能修改。"
                }
            } else if let legacyData = defaults.data(forKey: key) {
                if let decoded = try? JSONDecoder().decode(PlannerSnapshot.self, from: legacyData) {
                    snapshot = decoded
                    do {
                        try Self.writeProtectedSnapshot(legacyData, to: resolvedStorageURL)
                        defaults.removeObject(forKey: key)
                    } catch {
                        storageIssue = "本机数据无法保存，请重新打开应用后重试。"
                    }
                } else {
                    storageIssue = "本机数据无法读取，暂时不能修改。"
                }
            }
        } else if let data = defaults.data(forKey: key) {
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
        todoSortMode = snapshot.todoSortMode ?? .date
        manualOrder = snapshot.manualOrder
        reconcile(now: now)
        if storageIssue == nil, snapshot.timer == timer {
            focusNotifications?.synchronize(timer, restoring: true)
        }
    }

    func items(on day: String) -> [PlannerItem] {
        guard let dayStart = CampusClock.date(day),
              let nextDay = CampusClock.calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allItems.filter { item in
            guard let start = item.scheduledAt, start < nextDay else { return false }
            return item.scheduledEndAt.map { $0 > dayStart } ?? (start >= dayStart)
        }
            .sorted { ($0.scheduledAt ?? .distantFuture) < ($1.scheduledAt ?? .distantFuture) }
    }

    func overdueItems(before day: String) -> [PlannerItem] {
        guard let dayStart = CampusClock.date(day) else { return [] }
        return allItems.filter { item in
            guard !item.isCompleted, let start = item.scheduledAt else { return false }
            return item.scheduledEndAt.map { $0 <= dayStart } ?? (start < dayStart)
        }
        .sorted { ($0.scheduledAt ?? .distantPast) > ($1.scheduledAt ?? .distantPast) }
    }

    var unscheduledItems: [PlannerItem] { allItems.filter { $0.scheduledAt == nil } }
    func focusedMinutes(on day: String) -> Int {
        records.filter { CampusClock.day($0.finishedAt) == day }.reduce(0) { $0 + $1.minutes }
    }

    func todoItems(completed: Bool) -> [PlannerItem] {
        let indexed = allItems.enumerated().filter { $0.element.isCompleted == completed }
        if todoSortMode == .manual {
            let order = manualOrder ?? []
            let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
            return indexed.sorted { lhs, rhs in
                let a = positions[lhs.element.id] ?? Int.max
                let b = positions[rhs.element.id] ?? Int.max
                return a == b ? lhs.offset < rhs.offset : a < b
            }.map(\.element)
        }
        return orderedTodoItems(indexed, completed: completed, mode: todoSortMode)
    }

    private func orderedTodoItems(_ indexed: [(offset: Int, element: PlannerItem)], completed: Bool, mode: PlannerTodoSortMode) -> [PlannerItem] {
        indexed.sorted { lhs, rhs in
            let a = lhs.element, b = rhs.element
            if mode == .importance {
                let ar = (a.todo?.importance ?? .normal).rank, br = (b.todo?.importance ?? .normal).rank
                if ar != br { return ar < br }
            }
            if !completed {
                switch (a.todo?.dueAt, b.todo?.dueAt) {
                case let (x?, y?): return x == y ? a.id.uuidString < b.id.uuidString : x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            }
            let aTime = completed ? a.completedAt : a.createdAt
            let bTime = completed ? b.completedAt : b.createdAt
            switch (aTime, bTime) {
            case let (x?, y?): return x == y ? a.id.uuidString < b.id.uuidString : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    @discardableResult
    func setTodoSortMode(_ mode: PlannerTodoSortMode) -> Bool {
        guard storageIssue == nil else { return false }
        if mode == .manual && manualOrder == nil {
            let indexed = Array(allItems.enumerated())
            manualOrder = orderedTodoItems(indexed.filter { !$0.element.isCompleted }, completed: false, mode: .date).map(\.id)
                + orderedTodoItems(indexed.filter { $0.element.isCompleted }, completed: true, mode: .date).map(\.id)
        }
        todoSortMode = mode
        persist()
        return storageIssue == nil
    }

    @discardableResult
    func moveTodoItem(_ id: UUID, direction: PlannerTodoMove, expectedNeighbor: UUID) -> Bool {
        guard storageIssue == nil, todoSortMode == .manual,
              let item = allItems.first(where: { $0.id == id }) else { return false }
        let visible = todoItems(completed: item.isCompleted).map(\.id)
        guard let index = visible.firstIndex(of: id) else { return false }
        let target = index + (direction == .up ? -1 : 1)
        guard visible.indices.contains(target), visible[target] == expectedNeighbor else { return false }
        guard var order = manualOrder, let sourceRank = order.firstIndex(of: id),
              let neighborRank = order.firstIndex(of: expectedNeighbor) else { return false }
        order.swapAt(sourceRank, neighborRank)
        manualOrder = order
        persist()
        return storageIssue == nil
    }

    private func removeManualItem(_ id: UUID) {
        manualOrder?.removeAll { $0 == id }
    }

    @discardableResult
    func saveItem(
        id: UUID? = nil, title: String, scheduledAt: Date?, scheduledEndAt: Date? = nil,
        reminderAt: Date? = nil, todo: PlannerTodoDetails? = nil, now: Date = .now
    ) -> UUID? {
        guard storageIssue == nil else { return nil }
        if let end = scheduledEndAt {
            guard let start = scheduledAt, end > start else { return nil }
        }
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
            allItems[index].scheduledEndAt = scheduledEndAt
            allItems[index].reminderAt = reminderAt
            if let todo { allItems[index].todo = todo }
            savedID = id
        } else {
            let item = PlannerItem(title: clean, scheduledAt: scheduledAt, reminderAt: reminderAt,
                                   todo: todo, createdAt: now, scheduledEndAt: scheduledEndAt)
            allItems.append(item)
            manualOrder?.append(item.id)
            savedID = item.id
        }
        persist()
        return storageIssue == nil ? savedID : nil
    }
    @discardableResult
    func toggleItem(_ id: UUID, expectedCompleted: Bool? = nil, now: Date = .now) -> PlannerItem? {
        guard storageIssue == nil, let index = allItems.firstIndex(where: { $0.id == id }),
              expectedCompleted == nil || allItems[index].isCompleted == expectedCompleted else { return nil }
        invalidateReminderResult(id)
        allItems[index].isCompleted.toggle()
        allItems[index].completedAt = allItems[index].isCompleted ? now : nil
        persist()
        return storageIssue == nil ? allItems[index] : nil
    }
    func deleteItem(_ id: UUID) {
        guard storageIssue == nil else { return }
        invalidateReminderResult(id)
        allItems.removeAll { $0.id == id }
        removeManualItem(id)
        persist()
    }
    private func invalidateReminderResult(_ id: UUID) {
        reminderAttempts[id] = nil
        reminderFailures.removeAll { $0.id == id }
    }

    func dismissReminderFailure(_ id: UUID) {
        reminderFailures.removeAll { $0.id == id }
    }

    func reminderRetryTime(for id: UUID, now: Date = .now) -> Date? {
        guard reminderAttempts[id] == nil,
              let failure = reminderFailures.first(where: { $0.id == id }),
              let item = allItems.first(where: { $0.id == id }),
              !item.isCompleted, item.reminderAt == failure.reminder,
              Date(timeIntervalSince1970: floor(failure.reminder.timeIntervalSince1970)) > now else { return nil }
        return failure.reminder
    }

    func beginReminderAttempt(for id: UUID) -> UUID {
        let attempt = UUID()
        reminderAttempts[id] = attempt
        return attempt
    }

    func finishReminderAttempt(for id: UUID, attempt: UUID) -> Bool {
        guard reminderAttempts[id] == attempt else { return false }
        reminderAttempts[id] = nil
        return true
    }

    func updateReminderFeedback(id: UUID, reminder: Date, scheduled: Set<UUID>) {
        guard let current = allItems.first(where: { $0.id == id }),
              !current.isCompleted, current.reminderAt == reminder else { return }
        reminderFailures.removeAll { $0.id == id }
        if !scheduled.contains(id) {
            reminderFailures.append(ReminderReopenFailure(id: id, title: current.title, reminder: reminder))
        }
    }

    @discardableResult
    func trackReopenedReminder(id: UUID, reminder: Date, update: Task<Set<UUID>, Never>) -> Task<Void, Never> {
        let attempt = beginReminderAttempt(for: id)
        return Task {
            let scheduled = await update.value
            guard finishReminderAttempt(for: id, attempt: attempt) else { return }
            updateReminderFeedback(id: id, reminder: reminder, scheduled: scheduled)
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
        setFocusTimer(FocusTimer(phase: phase, minutes: minutes,
                                 deadline: now.addingTimeInterval(Double(minutes * 60)),
                                 pausedSeconds: nil, tagName: selectedTagName), requestPermission: true)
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
        setFocusTimer(current)
    }
    func resume(now: Date = .now) {
        guard storageIssue == nil, var current = timer, let seconds = current.pausedSeconds else { return }
        current.deadline = now.addingTimeInterval(seconds)
        current.pausedSeconds = nil
        setFocusTimer(current, requestPermission: true)
    }
    func extendFocus(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, var current = timer, current.minutes <= Int.max / 60 - 5 else { return }
        current.minutes += 5
        if let deadline = current.deadline { current.deadline = deadline.addingTimeInterval(300) }
        if let paused = current.pausedSeconds { current.pausedSeconds = paused + 300 }
        if current.deadline == nil {
            timer = current
            persist()
        } else {
            setFocusTimer(current, requestPermission: true)
        }
    }

    func stopFocus(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, let current = timer else { return }
        recordInterruptedFocus(current, now: now)
        completedPhase = nil
        setFocusTimer(nil)
    }

    func skipFocus(workMinutes: Int, restMinutes: Int, now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, let current = timer else { return }
        let next: FocusPhase = current.phase == .work ? .rest : .work
        let minutes = next == .work ? workMinutes : restMinutes
        guard (1...180).contains(minutes) else { return }
        recordInterruptedFocus(current, now: now)
        completedPhase = nil
        setFocusTimer(FocusTimer(phase: next, minutes: minutes,
                                 deadline: now.addingTimeInterval(Double(minutes * 60)),
                                 pausedSeconds: nil, tagName: current.tagName), requestPermission: true)
    }

    private func recordInterruptedFocus(_ current: FocusTimer, now: Date) {
        guard current.phase == .work else { return }
        let remaining = max(0, current.pausedSeconds ?? current.deadline?.timeIntervalSince(now) ?? 0)
        let minutes = max(0, current.minutes - Int(ceil(remaining / 60)))
        if minutes > 0 { records.append(FocusRecord(finishedAt: now, minutes: minutes, tagName: current.tagName)) }
    }

    func cancel(now: Date = .now) {
        reconcile(now: now)
        guard storageIssue == nil, timer != nil else { return }
        setFocusTimer(nil)
    }
    func reconcile(now: Date = .now) {
        guard storageIssue == nil, let current = timer, let deadline = current.deadline, deadline <= now else { return }
        if current.phase == .work {
            records.append(FocusRecord(finishedAt: deadline, minutes: current.minutes, tagName: current.tagName))
        }
        completedPhase = current.phase
        setFocusTimer(nil)
        if storageIssue == nil {
            defaults.set((current.phase == .work ? FocusPhase.rest : .work).rawValue, forKey: "focus.nextPhase")
        }
    }
    private func setFocusTimer(_ value: FocusTimer?, requestPermission: Bool = false) {
        timer = value
        persist()
        focusNotifications?.synchronize(storageIssue == nil ? value : nil, requestPermission: requestPermission)
    }

    private func persist() {
        guard storageIssue == nil else { return }
        do {
            let data = try JSONEncoder().encode(PlannerSnapshot(items: allItems, records: records, timer: timer, tags: tags, selectedTagID: selectedTagID, todoSortMode: todoSortMode, manualOrder: manualOrder))
            if let storageURL {
                try Self.writeProtectedSnapshot(data, to: storageURL)
            } else {
                defaults.set(data, forKey: key)
            }
        } catch {
            storageIssue = "本机数据无法保存，请重新打开应用后重试。"
        }
        revision &+= 1
    }

    private static func writeProtectedSnapshot(_ data: Data, to fileURL: URL) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        excludeFromBackup(dir)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        excludeFromBackup(fileURL)
    }

    private static func protectFileAndExcludeFromBackup(_ fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: fileURL.path
        )
        excludeFromBackup(fileURL)
    }

    private static func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }
}
