import Foundation

struct CardBalanceWidgetPresentation: Equatable, Sendable {
    struct BalanceContent: Equatable, Sendable {
        let totalText: String
        let balanceText: String
        let transitionText: String
        let mainRatio: Double
        let updatedLabel: String
        let deltaText: String?
        let isPositiveDelta: Bool
        let recentTotalsCents: [Int64]
        let isLowBalance: Bool
    }

    enum Mode: Equatable, Sendable {
        case balance(BalanceContent)
        case state(headline: String, detail: String, isWarning: Bool)
    }

    static let lowBalanceThresholdCents: Int64 = 2000

    let mode: Mode
    let deepLinkURL: URL

    static func build(from payload: CardBalanceWidgetPayload?, now: Date = .now) -> Self {
        guard let payload else {
            return Self(
                mode: .state(
                    headline: "尚未绑定",
                    detail: "打开应用设置学校账号",
                    isWarning: false
                ),
                deepLinkURL: CompanionWidgetDeepLink.accountURL
            )
        }

        switch payload.status {
        case .noAccount:
            return Self(
                mode: .state(
                    headline: "尚未绑定",
                    detail: "打开应用设置学校账号",
                    isWarning: false
                ),
                deepLinkURL: CompanionWidgetDeepLink.accountURL
            )
        case .loading:
            return Self(
                mode: .state(
                    headline: "正在读取账号",
                    detail: "稍后自动恢复",
                    isWarning: false
                ),
                deepLinkURL: CompanionWidgetDeepLink.cardBalanceURL
            )
        case .cleaning:
            return Self(
                mode: .state(
                    headline: "清理中",
                    detail: "旧身份数值已隐藏",
                    isWarning: false
                ),
                deepLinkURL: CompanionWidgetDeepLink.cardBalanceURL
            )
        case .reconfigure:
            return Self(
                mode: .state(
                    headline: "需重新保存",
                    detail: "打开应用处理账号",
                    isWarning: true
                ),
                deepLinkURL: CompanionWidgetDeepLink.accountURL
            )
        case .invalidStudentID:
            return Self(
                mode: .state(
                    headline: "无法查询",
                    detail: "登录名不是有效学号",
                    isWarning: true
                ),
                deepLinkURL: CompanionWidgetDeepLink.accountURL
            )
        case .ready:
            guard let totalText = nonEmptyText(payload.totalBalanceText),
                  let balanceText = nonEmptyText(payload.balanceText),
                  let transitionText = nonEmptyText(payload.transitionText),
                  let totalCents = payload.totalCents,
                  let balanceCents = payload.balanceCents,
                  let transitionCents = payload.transitionCents,
                  let fetchedMillis = payload.fetchedAtEpochMillis else {
                return Self(
                    mode: .state(
                        headline: "尚未查询",
                        detail: "已绑定 · 打开应用刷新余额",
                        isWarning: false
                    ),
                    deepLinkURL: CompanionWidgetDeepLink.cardBalanceURL
                )
            }

            let fetchedAt = Date(timeIntervalSince1970: Double(fetchedMillis) / 1000.0)
            let updatedLabel = "\(WidgetCampusClock.shortUpdatedLabel(from: fetchedAt, relativeTo: now)) 更新"
            let mainRatio: Double
            if totalCents > 0, balanceCents >= 0, transitionCents >= 0 {
                mainRatio = min(1, max(0, Double(balanceCents) / Double(totalCents)))
            } else {
                mainRatio = totalCents > 0 ? 1 : 0
            }

            let deltaInfo = formatDelta(from: payload.recentTotalsCents)
            let content = BalanceContent(
                totalText: totalText,
                balanceText: balanceText,
                transitionText: transitionText,
                mainRatio: mainRatio,
                updatedLabel: updatedLabel,
                deltaText: deltaInfo?.text,
                isPositiveDelta: deltaInfo?.isPositive ?? false,
                recentTotalsCents: payload.recentTotalsCents,
                isLowBalance: totalCents < lowBalanceThresholdCents
            )
            return Self(mode: .balance(content), deepLinkURL: CompanionWidgetDeepLink.cardBalanceURL)
        }
    }

    private static func formatDelta(from totals: [Int64]) -> (text: String, isPositive: Bool)? {
        guard totals.count >= 2,
              let previous = totals.dropLast().last,
              let current = totals.last else {
            return nil
        }
        let delta = current - previous
        guard delta != 0 else { return nil }
        let absDelta = delta >= 0 ? delta : -delta
        let whole = absDelta / 100
        let frac = absDelta % 100
        let sign = delta > 0 ? "+" : "-"
        return (String(format: "%@%lld.%02lld", sign, whole, frac), delta > 0)
    }
}

enum CardBalanceWidgetTimeline {
    static func entryDates(for _: CardBalanceWidgetPayload?, from now: Date) -> (entries: [Date], reloadAfter: Date) {
        let midnight = WidgetCampusClock.nextMidnight(after: now)
        let entries = midnight > now ? [now, midnight] : [now]
        return (entries: entries, reloadAfter: midnight)
    }
}

struct PowerWidgetPresentation: Equatable, Sendable {
    struct ReadingContent: Equatable, Sendable {
        let building: String
        let room: String
        let kwh: String
        let sourceLabel: String
        let updatedLabel: String
        let isLowPower: Bool
    }

    enum Mode: Equatable, Sendable {
        case reading(ReadingContent)
        case empty(buildingLabel: String, headline: String, detail: String)
    }

    static let lowPowerThresholdKwh = 20.0

    let mode: Mode
    let deepLinkURL: URL

    static func build(from payload: PowerWidgetPayload?, now: Date = .now) -> Self {
        guard let payload,
              payload.status == .ready,
              let building = nonEmptyText(payload.building),
              let room = nonEmptyText(payload.room),
              let kwh = nonEmptyText(payload.kwh),
              let recordedMillis = payload.recordedAtEpochMillis else {
            return Self(
                mode: .empty(
                    buildingLabel: "未设置房间",
                    headline: "尚未查询",
                    detail: "先在应用查询或记录一次"
                ),
                deepLinkURL: CompanionWidgetDeepLink.powerURL
            )
        }

        let recordedAt = Date(timeIntervalSince1970: Double(recordedMillis) / 1000.0)
        let updatedLabel = "\(WidgetCampusClock.shortUpdatedLabel(from: recordedAt, relativeTo: now)) 更新"
        let numericKwh = Double(kwh)
        let isLowPower = numericKwh.map { $0.isFinite && $0 < lowPowerThresholdKwh } ?? false

        let content = ReadingContent(
            building: building,
            room: room,
            kwh: kwh,
            sourceLabel: payload.isQueried ? "校方查询" : "手工记录",
            updatedLabel: updatedLabel,
            isLowPower: isLowPower
        )
        return Self(mode: .reading(content), deepLinkURL: CompanionWidgetDeepLink.powerURL)
    }
}

enum PowerWidgetTimeline {
    static func entryDates(for _: PowerWidgetPayload?, from now: Date) -> (entries: [Date], reloadAfter: Date) {
        let midnight = WidgetCampusClock.nextMidnight(after: now)
        let entries = midnight > now ? [now, midnight] : [now]
        return (entries: entries, reloadAfter: midnight)
    }
}

struct TodoWidgetPresentation: Equatable, Sendable {
    struct Row: Equatable, Identifiable, Sendable {
        let id: String
        let title: String
        let deadlineLabel: String?
        let isOverdue: Bool
        let importance: TodoWidgetImportance
        let deepLinkURL: URL
    }

    enum Mode: Equatable, Sendable {
        case tasks(rows: [Row])
        case empty(headline: String, detail: String)
        case notSynced(headline: String, detail: String)
        case readFailed(headline: String, detail: String)
    }

    let mode: Mode
    let countLabel: String
    let incompleteCount: Int?
    let completedCount: Int
    let overdueCount: Int
    let deepLinkURL: URL
    let createURL: URL

    var canCreateTask: Bool {
        if case .readFailed = mode { return false }
        return true
    }

    func visibleRows(limit: Int) -> (rows: [Row], overflow: Int) {
        guard case .tasks(let rows) = mode else {
            return ([], 0)
        }
        let cappedLimit = max(0, limit)
        let slice = Array(rows.prefix(cappedLimit))
        let total = max(incompleteCount ?? rows.count, rows.count)
        return (slice, max(0, total - slice.count))
    }

    static func build(from payload: TodoWidgetPayload?, now: Date = .now) -> Self {
        let deepLink = CompanionWidgetDeepLink.todoURL
        let createURL = CompanionWidgetDeepLink.todoCreateURL

        guard let payload else {
            return Self(
                mode: .notSynced(
                    headline: "尚未同步待办",
                    detail: "打开应用后自动同步"
                ),
                countLabel: "—",
                incompleteCount: nil,
                completedCount: 0,
                overdueCount: 0,
                deepLinkURL: deepLink,
                createURL: createURL
            )
        }

        if payload.status == .readFailed {
            return Self(
                mode: .readFailed(
                    headline: "读取失败",
                    detail: "打开应用重试"
                ),
                countLabel: "—",
                incompleteCount: nil,
                completedCount: 0,
                overdueCount: 0,
                deepLinkURL: deepLink,
                createURL: createURL
            )
        }

        let incomplete = max(0, payload.incompleteCount)
        let completed = max(0, payload.completedCount)
        let countLabel = "\(incomplete) 项未完成"

        if incomplete == 0 || payload.tasks.isEmpty {
            let emptyHeadline = incomplete == 0 ? "暂无待办" : "\(incomplete) 项待办"
            let emptyDetail = incomplete == 0
                ? (completed > 0 ? "已完成 \(completed) 项 · 点按管理待办" : "点 + 或打开应用新建")
                : "打开应用查看完整清单"
            return Self(
                mode: .empty(headline: emptyHeadline, detail: emptyDetail),
                countLabel: countLabel,
                incompleteCount: incomplete,
                completedCount: completed,
                overdueCount: 0,
                deepLinkURL: deepLink,
                createURL: createURL
            )
        }

        let nowMillis = Int64(now.timeIntervalSince1970 * 1000)
        var overdueCount = 0
        let rows = payload.tasks.map { task -> Row in
            var deadlineLabel: String?
            var isOverdue = false
            if let dueMillis = task.dueAtEpochMillis {
                let dueDate = Date(timeIntervalSince1970: Double(dueMillis) / 1000.0)
                let formatted = WidgetCampusClock.monthDayClock(dueDate)
                isOverdue = dueMillis < nowMillis
                if isOverdue {
                    overdueCount += 1
                    deadlineLabel = "已逾期 · 截止 \(formatted)"
                } else {
                    deadlineLabel = "截止 \(formatted)"
                }
            }
            return Row(
                id: task.id,
                title: task.title,
                deadlineLabel: deadlineLabel,
                isOverdue: isOverdue,
                importance: task.importance,
                deepLinkURL: CompanionWidgetDeepLink.todoItemURL(id: task.id)
            )
        }

        return Self(
            mode: .tasks(rows: rows),
            countLabel: countLabel,
            incompleteCount: incomplete,
            completedCount: completed,
            overdueCount: overdueCount,
            deepLinkURL: deepLink,
            createURL: createURL
        )
    }
}

enum TodoWidgetTimeline {
    static func entryDates(for payload: TodoWidgetPayload?, from now: Date) -> (entries: [Date], reloadAfter: Date) {
        let midnight = WidgetCampusClock.nextMidnight(after: now)
        var dates: Set<Date> = [now]
        if let payload, payload.status == .ready {
            for task in payload.tasks {
                guard let dueMillis = task.dueAtEpochMillis else { continue }
                let dueDate = Date(timeIntervalSince1970: Double(dueMillis) / 1000.0)
                if dueDate > now && dueDate < midnight {
                    dates.insert(dueDate)
                }
            }
        }
        if midnight > now {
            dates.insert(midnight)
        }
        let sorted = Array(dates.sorted().prefix(24))
        return (entries: sorted, reloadAfter: midnight)
    }
}

private func nonEmptyText(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}
