import Foundation
import Observation

enum PlannerImportance: String, Codable, CaseIterable, Sendable {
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

enum PlannerTodoSortMode: String, Codable, CaseIterable, Sendable {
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

struct PlannerTodoDetails: Codable, Equatable, Sendable {
    var dueAt: Date? = nil
    var importance: PlannerImportance = .normal
}

struct PlannerItem: Identifiable, Codable, Equatable, Sendable {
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

struct FocusRecord: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var finishedAt: Date
    var minutes: Int
    var tagName: String? = nil
}

struct FocusTag: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var archived = false
}

enum FocusPhase: String, Codable, CaseIterable, Sendable {
    case work, rest
    var label: String { self == .work ? "专注" : "休息" }
}

struct FocusTimer: Codable, Equatable, Sendable {
    var phase: FocusPhase
    var minutes: Int
    var deadline: Date?
    var pausedSeconds: TimeInterval?
    var tagName: String? = nil
}

private struct PlannerSnapshot: Codable, Sendable {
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
    private let storage: PlannerStorage
    private let focusNotifications: FocusNotifications?
    private(set) var allItems: [PlannerItem] = []
    private(set) var records: [FocusRecord] = []
    private(set) var timer: FocusTimer?
    private(set) var tags: [FocusTag] = []
    private(set) var selectedTagID: UUID?
    private(set) var todoSortMode: PlannerTodoSortMode = .date
    private var manualOrder: [UUID]?
    private(set) var completedPhase: FocusPhase?
    private(set) var storageIssue: String?
    private(set) var isRestoring = true
    private(set) var isSaving = false
    private(set) var revision = 0
    private(set) var agendaRevision = 0
    private(set) var hasPendingAgendaChanges = false
    private(set) var canRetrySave = false
    var canEdit: Bool { !isRestoring && storageIssue == nil }
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSave: PlannerSnapshot?
    @ObservationIgnored private var nextFocusPhase: FocusPhase?
    @ObservationIgnored private var pendingFocusNotification: (timer: FocusTimer?, requestPermission: Bool)?
    private var reminderAttempts: [UUID: UUID] = [:]
    private(set) var reminderFailures: [ReminderReopenFailure] = []

    init(defaults: UserDefaults = .standard, key: String = "localPlanner.v1", storageURL: URL? = nil,
         now: Date? = nil, focusNotifications: FocusNotifications? = nil) {
        let storage = PlannerStorage(defaults: defaults, key: key, storageURL: storageURL)
        self.storage = storage
        self.focusNotifications = focusNotifications
        restoreTask = Task { [weak self] in
            let (snapshot, issue) = await storage.restore()
            self?.applyRestoredSnapshot(snapshot, issue: issue, now: now ?? .now)
        }
    }

    func waitUntilRestored() async {
        await restoreTask?.value
    }

    private func applyRestoredSnapshot(_ snapshot: PlannerSnapshot, issue: String?, now: Date) {
        allItems = snapshot.items
        records = snapshot.records
        timer = snapshot.timer
        tags = snapshot.tags ?? ["听课", "自习", "背单词", "写代码"].map { FocusTag(name: $0) }
        selectedTagID = snapshot.selectedTagID
        todoSortMode = snapshot.todoSortMode ?? .date
        manualOrder = snapshot.manualOrder
        storageIssue = issue
        isRestoring = false
        agendaRevision &+= 1
        reconcile(now: now)
        if issue == nil, snapshot.timer == timer {
            focusNotifications?.synchronize(timer, restoring: true)
        }
        restoreTask = nil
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
        guard canEdit else { return false }
        if mode == .manual && manualOrder == nil {
            let indexed = Array(allItems.enumerated())
            manualOrder = orderedTodoItems(indexed.filter { !$0.element.isCompleted }, completed: false, mode: .date).map(\.id)
                + orderedTodoItems(indexed.filter { $0.element.isCompleted }, completed: true, mode: .date).map(\.id)
        }
        todoSortMode = mode
        persist(agendaChanged: true)
        return true
    }

    @discardableResult
    func moveTodoItem(_ id: UUID, direction: PlannerTodoMove, expectedNeighbor: UUID) -> Bool {
        guard canEdit, todoSortMode == .manual,
              let item = allItems.first(where: { $0.id == id }) else { return false }
        let visible = todoItems(completed: item.isCompleted).map(\.id)
        guard let index = visible.firstIndex(of: id) else { return false }
        let target = index + (direction == .up ? -1 : 1)
        guard visible.indices.contains(target), visible[target] == expectedNeighbor else { return false }
        guard var order = manualOrder, let sourceRank = order.firstIndex(of: id),
              let neighborRank = order.firstIndex(of: expectedNeighbor) else { return false }
        order.swapAt(sourceRank, neighborRank)
        manualOrder = order
        persist(agendaChanged: true)
        return true
    }

    private func removeManualItem(_ id: UUID) {
        manualOrder?.removeAll { $0 == id }
    }

    @discardableResult
    func saveItem(
        id: UUID? = nil, title: String, scheduledAt: Date?, scheduledEndAt: Date? = nil,
        reminderAt: Date? = nil, todo: PlannerTodoDetails? = nil, now: Date = .now
    ) -> UUID? {
        guard canEdit else { return nil }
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
        persist(agendaChanged: true)
        return savedID
    }
    @discardableResult
    func toggleItem(_ id: UUID, expectedCompleted: Bool? = nil, now: Date = .now) -> PlannerItem? {
        guard canEdit, let index = allItems.firstIndex(where: { $0.id == id }),
              expectedCompleted == nil || allItems[index].isCompleted == expectedCompleted else { return nil }
        invalidateReminderResult(id)
        allItems[index].isCompleted.toggle()
        allItems[index].completedAt = allItems[index].isCompleted ? now : nil
        persist(agendaChanged: true)
        return allItems[index]
    }
    func deleteItem(_ id: UUID) {
        guard canEdit, allItems.contains(where: { $0.id == id }) else { return }
        invalidateReminderResult(id)
        allItems.removeAll { $0.id == id }
        removeManualItem(id)
        persist(agendaChanged: true)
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
        guard canEdit else { return false }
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
        return true
    }

    @discardableResult
    func renameTag(_ id: UUID, name: String) -> Bool {
        guard canEdit, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !tags.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else { return false }
        tags[index].name = clean
        persist()
        return true
    }

    func archiveTag(_ id: UUID) {
        guard canEdit, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return }
        tags[index].archived = true
        if selectedTagID == id { selectedTagID = nil }
        persist()
    }

    func selectTag(_ id: UUID?) {
        guard canEdit, id == nil || activeTags.contains(where: { $0.id == id }) else { return }
        selectedTagID = id
        persist()
    }

    @discardableResult
    func addManualFocus(minutes: Int, daysBack: Int, now: Date = .now) -> Bool {
        guard canEdit, (1...9999).contains(minutes), (0...2).contains(daysBack),
              let date = CampusClock.calendar.date(byAdding: .day, value: -daysBack, to: now) else { return false }
        records.append(FocusRecord(finishedAt: date, minutes: minutes, tagName: selectedTagName))
        persist()
        return true
    }

    func start(phase: FocusPhase, minutes: Int, now: Date = .now) {
        guard canEdit, timer == nil, (1...180).contains(minutes) else { return }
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
        guard canEdit, var current = timer, let deadline = current.deadline else { return }
        current.pausedSeconds = max(0, deadline.timeIntervalSince(now))
        current.deadline = nil
        setFocusTimer(current)
    }
    func resume(now: Date = .now) {
        guard canEdit, var current = timer, let seconds = current.pausedSeconds else { return }
        current.deadline = now.addingTimeInterval(seconds)
        current.pausedSeconds = nil
        setFocusTimer(current, requestPermission: true)
    }
    func extendFocus(now: Date = .now) {
        reconcile(now: now)
        guard canEdit, var current = timer, current.minutes <= Int.max / 60 - 5 else { return }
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
        guard canEdit, let current = timer else { return }
        recordInterruptedFocus(current, now: now)
        completedPhase = nil
        setFocusTimer(nil)
    }

    func skipFocus(workMinutes: Int, restMinutes: Int, now: Date = .now) {
        reconcile(now: now)
        guard canEdit, let current = timer else { return }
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
        guard canEdit, timer != nil else { return }
        setFocusTimer(nil)
    }
    func reconcile(now: Date = .now) {
        guard canEdit, let current = timer, let deadline = current.deadline, deadline <= now else { return }
        if current.phase == .work {
            records.append(FocusRecord(finishedAt: deadline, minutes: current.minutes, tagName: current.tagName))
        }
        completedPhase = current.phase
        nextFocusPhase = current.phase == .work ? .rest : .work
        setFocusTimer(nil)
    }
    private func setFocusTimer(_ value: FocusTimer?, requestPermission: Bool = false) {
        timer = value
        pendingFocusNotification = (value, requestPermission)
        persist()
    }

    private func persist(agendaChanged: Bool = false) {
        pendingSave = PlannerSnapshot(items: allItems, records: records, timer: timer, tags: tags,
                                      selectedTagID: selectedTagID, todoSortMode: todoSortMode, manualOrder: manualOrder)
        revision &+= 1
        if agendaChanged {
            agendaRevision &+= 1
            hasPendingAgendaChanges = true
        }
        startSaving()
    }

    func retrySave() {
        guard canRetrySave else { return }
        startSaving()
    }

    @discardableResult
    func waitForPendingWrites() async -> Bool {
        while let saveTask { await saveTask.value }
        return canEdit && pendingSave == nil
    }

    private func startSaving() {
        guard saveTask == nil else { return }
        canRetrySave = false
        isSaving = true
        saveTask = Task {
            // A newer complete snapshot covers every accepted edit in the in-flight snapshot.
            while let snapshot = pendingSave {
                pendingSave = nil
                let phase = nextFocusPhase
                let notification = pendingFocusNotification
                nextFocusPhase = nil
                pendingFocusNotification = nil
                if await storage.save(snapshot, nextFocusPhase: phase) {
                    storageIssue = nil
                    if let notification {
                        focusNotifications?.synchronize(notification.timer, requestPermission: notification.requestPermission)
                    }
                    continue
                }
                nextFocusPhase = nextFocusPhase ?? phase
                pendingFocusNotification = pendingFocusNotification ?? notification
                if pendingSave == nil {
                    pendingSave = snapshot
                    storageIssue = "本机数据未保存，请重试保存。"
                    canRetrySave = true
                    break
                }
            }
            if pendingSave == nil { hasPendingAgendaChanges = false }
            isSaving = false
            saveTask = nil
        }
    }
}

// UserDefaults is thread-safe and the remaining storage configuration is immutable.
private final class PlannerStorage: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "com.upcpocket.planner-storage", qos: .userInitiated)
    private let defaults: UserDefaults
    private let key: String
    private let overrideURL: URL?
    private let usesAppSupport: Bool

    init(defaults: UserDefaults, key: String, storageURL: URL?) {
        self.defaults = defaults
        self.key = key
        overrideURL = storageURL
        usesAppSupport = defaults === UserDefaults.standard
    }

    private func fileURL() throws -> URL? {
        if let overrideURL { return overrideURL }
        guard usesAppSupport else { return nil }
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
            .appendingPathComponent("UPCPocketPlanner", isDirectory: true)
            .appendingPathComponent("local-planner-v1.json", isDirectory: false)
    }

    func restore() async -> (PlannerSnapshot, String?) {
        await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume(returning: self.readSnapshot()) }
        }
    }

    private func readSnapshot() -> (PlannerSnapshot, String?) {
        let url: URL?
        do {
            url = try fileURL()
        } catch {
            return (PlannerSnapshot(), "本机数据无法读取，暂时不能修改。")
        }
        if let url {
            do {
                let data = try Data(contentsOf: url)
                let snapshot = try JSONDecoder().decode(PlannerSnapshot.self, from: data)
                Self.excludeFromBackup(url.deletingLastPathComponent())
                Self.protectFileAndExcludeFromBackup(url)
                defaults.removeObject(forKey: key)
                return (snapshot, nil)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // A missing file can be migrated. Unreadable or corrupt files must survive.
            } catch {
                return (PlannerSnapshot(), "本机数据无法读取，暂时不能修改。")
            }
        }
        guard let legacy = defaults.object(forKey: key) else { return (PlannerSnapshot(), nil) }
        guard let data = legacy as? Data,
              let snapshot = try? JSONDecoder().decode(PlannerSnapshot.self, from: data) else {
            return (PlannerSnapshot(), "本机数据无法读取，暂时不能修改。")
        }
        if let url {
            do {
                try Self.writeProtectedSnapshot(data, to: url)
                defaults.removeObject(forKey: key)
            } catch {
                return (snapshot, "本机数据无法迁移，请重新打开应用后重试。")
            }
        }
        return (snapshot, nil)
    }

    func save(_ snapshot: PlannerSnapshot, nextFocusPhase: FocusPhase?) async -> Bool {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                do {
                    let data = try JSONEncoder().encode(snapshot)
                    if let url = try self.fileURL() {
                        try Self.writeProtectedSnapshot(data, to: url)
                    } else {
                        self.defaults.set(data, forKey: self.key)
                    }
                    if let nextFocusPhase {
                        self.defaults.set(nextFocusPhase.rawValue, forKey: "focus.nextPhase")
                    }
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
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
