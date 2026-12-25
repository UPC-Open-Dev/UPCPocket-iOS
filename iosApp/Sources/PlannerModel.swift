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
    private let pendingWrites = PlannerWriteCoalescer(queue: PlannerStorage.queue)
    private let key: String
    private let storageURL: URL?
    private let backgroundFileStorage: Bool
    private let focusNotifications: FocusNotifications?
    private(set) var allItems: [PlannerItem] = []
    private(set) var records: [FocusRecord] = []
    private(set) var timer: FocusTimer?
    private(set) var tags: [FocusTag] = []
    private(set) var selectedTagID: UUID?
    private(set) var todoSortMode: PlannerTodoSortMode = .date
    private var manualOrder: [UUID]?
    private(set) var completedPhase: FocusPhase?
    private var storageFailure: PlannerStorage.Issue?
    var storageIssue: String? { storageFailure?.rawValue }
    private(set) var itemsRevision = 0
    private(set) var hasRestored = false
    private(set) var savedItemsRevision = 0
    private(set) var isWriting = false
    @ObservationIgnored private var writeGeneration = 0
    @ObservationIgnored private var pendingFocus: (timer: FocusTimer?, requestPermission: Bool)?
    private(set) var pendingCompletion: FocusPhase?
    @ObservationIgnored private var agendaIndex: PlannerAgendaIndex?
    @ObservationIgnored private var todoCache: [Bool: [PlannerItem]] = [:]

    var canRetrySave: Bool { storageFailure == .write && !isWriting }
    var hasSavedAgenda: Bool { hasRestored && savedItemsRevision == itemsRevision && storageFailure != .write }
    var canEdit: Bool { hasRestored && storageIssue == nil }
    private var reminderAttempts: [UUID: UUID] = [:]
    private(set) var reminderFailures: [ReminderReopenFailure] = []

    init(defaults: UserDefaults = .standard, key: String = "localPlanner.v1", storageURL: URL? = nil,
         now: Date = .now, focusNotifications: FocusNotifications? = nil, backgroundFileStorage: Bool = false) {
        self.defaults = defaults
        self.key = key
        let url = storageURL ?? (defaults === UserDefaults.standard
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("UPCPocketPlanner", isDirectory: true)
                .appendingPathComponent("local-planner-v1.json", isDirectory: false)
            : nil)
        self.storageURL = url
        self.backgroundFileStorage = backgroundFileStorage && url != nil
        self.focusNotifications = focusNotifications
        let legacyData = defaults.data(forKey: key)
        if self.backgroundFileStorage {
            PlannerStorage.queue.async { [weak self] in
                let restored = PlannerStorage.restore(from: url, legacyData: legacyData)
                DispatchQueue.main.async { [weak self] in self?.applyRestoration(restored, now: now) }
            }
        } else {
            applyRestoration(PlannerStorage.restore(from: url, legacyData: legacyData), now: now)
        }
    }

    private func applyRestoration(_ restored: PlannerStorage.Restoration, now: Date) {
        if restored.removeLegacy { defaults.removeObject(forKey: key) }
        let snapshot = restored.snapshot
        allItems = snapshot.items
        records = snapshot.records
        timer = snapshot.timer
        tags = snapshot.tags ?? ["听课", "自习", "背单词", "写代码"].map { FocusTag(name: $0) }
        selectedTagID = snapshot.selectedTagID
        todoSortMode = snapshot.todoSortMode ?? .date
        manualOrder = snapshot.manualOrder
        storageFailure = restored.issue
        invalidateItems()
        if restored.issue != .write {
            savedItemsRevision = itemsRevision
        } else {
            pendingFocus = (timer, false)
        }
        hasRestored = true
        reconcile(now: now)
        if canEdit, snapshot.timer == timer {
            focusNotifications?.synchronize(timer, restoring: true)
        }
    }

    private var indexedAgenda: PlannerAgendaIndex {
        _ = itemsRevision
        if let agendaIndex { return agendaIndex }
        let index = PlannerAgendaIndex(items: allItems)
        agendaIndex = index
        return index
    }

    func items(on day: String) -> [PlannerItem] { indexedAgenda.items(on: day) }
    func overdueItems(before day: String) -> [PlannerItem] { indexedAgenda.overdue(before: day) }
    func dueItems(on day: String) -> [PlannerItem] { indexedAgenda.dueItems(on: day) }
    var unscheduledItems: [PlannerItem] { indexedAgenda.unscheduled }

    private func invalidateItems() {
        itemsRevision &+= 1
        agendaIndex = nil
        todoCache.removeAll(keepingCapacity: true)
    }

    func focusedMinutes(on day: String) -> Int {
        records.filter { CampusClock.day($0.finishedAt) == day }.reduce(0) { $0 + $1.minutes }
    }

    func todoItems(completed: Bool) -> [PlannerItem] {
        _ = itemsRevision
        if let cached = todoCache[completed] { return cached }
        let items = sortedTodoItems(completed: completed)
        todoCache[completed] = items
        return items
    }

    private func sortedTodoItems(completed: Bool) -> [PlannerItem] {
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
        persist(changedItems: true)
        return storageIssue == nil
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
        persist(changedItems: true)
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
        persist(changedItems: true)
        return storageIssue == nil ? savedID : nil
    }
    @discardableResult
    func toggleItem(_ id: UUID, expectedCompleted: Bool? = nil, now: Date = .now) -> PlannerItem? {
        guard canEdit, let index = allItems.firstIndex(where: { $0.id == id }),
              expectedCompleted == nil || allItems[index].isCompleted == expectedCompleted else { return nil }
        invalidateReminderResult(id)
        allItems[index].isCompleted.toggle()
        allItems[index].completedAt = allItems[index].isCompleted ? now : nil
        persist(changedItems: true)
        return storageIssue == nil ? allItems[index] : nil
    }
    struct DeletedPlannerItem {
        let item: PlannerItem
        let manualIndex: Int?
    }

    struct DeletedFocusRecord: Equatable, Sendable {
        let record: FocusRecord
        let index: Int
    }

    func deleteItem(_ id: UUID) {
        guard canEdit else { return }
        invalidateReminderResult(id)
        allItems.removeAll { $0.id == id }
        removeManualItem(id)
        persist(changedItems: true)
    }

    @discardableResult
    func deleteItemWithUndo(_ id: UUID) -> DeletedPlannerItem? {
        guard canEdit, let item = allItems.first(where: { $0.id == id }) else { return nil }
        let manualIndex = manualOrder?.firstIndex(of: id)
        deleteItem(id)
        return DeletedPlannerItem(item: item, manualIndex: manualIndex)
    }

    @discardableResult
    func restoreDeletedItem(_ deleted: DeletedPlannerItem) -> Bool {
        guard canEdit, !allItems.contains(where: { $0.id == deleted.item.id }) else { return false }
        allItems.append(deleted.item)
        if var order = manualOrder {
            let insertAt = min(max(0, deleted.manualIndex ?? order.count), order.count)
            order.removeAll { $0 == deleted.item.id }
            order.insert(deleted.item.id, at: min(insertAt, order.count))
            manualOrder = order
        }
        persist(changedItems: true)
        return storageIssue == nil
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
        return storageIssue == nil
    }

    @discardableResult
    func renameTag(_ id: UUID, name: String) -> Bool {
        guard canEdit, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !tags.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else { return false }
        tags[index].name = clean
        persist()
        return storageIssue == nil
    }

    func archiveTag(_ id: UUID) {
        guard canEdit, let index = tags.firstIndex(where: { $0.id == id && !$0.archived }) else { return }
        tags[index].archived = true
        if selectedTagID == id { selectedTagID = nil }
        persist()
    }

    @discardableResult
    func unarchiveTag(_ id: UUID, restoreSelection: Bool = false) -> Bool {
        guard canEdit, let index = tags.firstIndex(where: { $0.id == id }) else { return false }
        tags[index].archived = false
        if restoreSelection { selectedTagID = id }
        persist()
        return storageIssue == nil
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
        return storageIssue == nil
    }

    @discardableResult
    func deleteFocusRecord(_ id: UUID) -> DeletedFocusRecord? {
        guard canEdit, let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        let record = records.remove(at: index)
        persist()
        return DeletedFocusRecord(record: record, index: index)
    }

    @discardableResult
    func restoreFocusRecord(_ deleted: DeletedFocusRecord) -> Bool {
        guard canEdit, !records.contains(where: { $0.id == deleted.record.id }) else { return false }
        let insertAt = min(max(0, deleted.index), records.count)
        records.insert(deleted.record, at: insertAt)
        persist()
        return storageIssue == nil
    }

    func start(phase: FocusPhase, minutes: Int, now: Date = .now) {
        guard canEdit, timer == nil, pendingCompletion == nil, (1...180).contains(minutes) else { return }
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
        pendingCompletion = current.phase
        setFocusTimer(nil)
    }
    private func setFocusTimer(_ value: FocusTimer?, requestPermission: Bool = false) {
        timer = value
        pendingFocus = (value, requestPermission)
        persist()
    }

    func flushPendingWrites() async -> Bool {
        // An edit can arrive while the barrier is queued. Include that generation as well.
        while backgroundFileStorage && (!hasRestored || isWriting) {
            await withCheckedContinuation { continuation in
                PlannerStorage.queue.async {
                    DispatchQueue.main.async { continuation.resume() }
                }
            }
        }
        return canEdit
    }

    private func persist(changedItems: Bool = false) {
        guard canEdit else { return }
        if changedItems { invalidateItems() }
        writeSnapshot()
    }

    func retrySave() {
        // Failed writes lock edits, so the current model is still the latest complete snapshot.
        guard canRetrySave else { return }
        writeSnapshot()
    }

    private func writeSnapshot() {
        let snapshot = PlannerSnapshot(
            items: allItems, records: records, timer: timer, tags: tags, selectedTagID: selectedTagID,
            todoSortMode: todoSortMode, manualOrder: manualOrder
        )
        if backgroundFileStorage, let storageURL {
            isWriting = true
            writeGeneration &+= 1
            let generation = writeGeneration
            pendingWrites.submit { [weak self] in
                let result = Result {
                    try PlannerStorage.write(JSONEncoder().encode(snapshot), to: storageURL)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.writeGeneration == generation else { return }
                    self.finishWrite(result)
                }
            }
            return
        }
        finishWrite(Result {
            let data = try JSONEncoder().encode(snapshot)
            if let storageURL { try PlannerStorage.write(data, to: storageURL) }
            else { defaults.set(data, forKey: key) }
        })
    }

    private func finishWrite(_ result: Result<Void, Error>) {
        isWriting = false
        guard case .success = result else {
            storageFailure = .write
            return
        }
        if storageIssue != nil {
            if storageURL != nil { defaults.removeObject(forKey: key) }
            storageFailure = nil
        }
        if savedItemsRevision != itemsRevision { savedItemsRevision = itemsRevision }
        if let pendingCompletion {
            let nextPhase: FocusPhase = pendingCompletion == .work ? .rest : .work
            defaults.set(nextPhase.rawValue, forKey: "focus.nextPhase")
            completedPhase = pendingCompletion
            self.pendingCompletion = nil
        }
        if let pendingFocus {
            focusNotifications?.synchronize(pendingFocus.timer, requestPermission: pendingFocus.requestPermission)
            self.pendingFocus = nil
        }
    }
}
