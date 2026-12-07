import SwiftUI
import WidgetKit

struct TodoWidgetEntry: TimelineEntry {
    let date: Date
    let payload: TodoWidgetPayload?
}

struct TodoWidgetTimelineProvider: TimelineProvider {
    private let store = TodoWidgetStore()

    func placeholder(in context: Context) -> TodoWidgetEntry {
        TodoWidgetEntry(date: .now, payload: Self.placeholderPayload(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodoWidgetEntry) -> Void) {
        let now = Date.now
        let payload = store.load() ?? (context.isPreview ? Self.placeholderPayload(now: now) : nil)
        completion(TodoWidgetEntry(date: now, payload: payload))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodoWidgetEntry>) -> Void) {
        let now = Date.now
        let payload = store.load()
        let schedule = TodoWidgetTimeline.entryDates(for: payload, from: now)
        let entries = schedule.entries.map { TodoWidgetEntry(date: $0, payload: payload) }
        completion(Timeline(entries: entries, policy: .after(schedule.reloadAfter)))
    }

    private static func placeholderPayload(now: Date) -> TodoWidgetPayload {
        let nowMillis = Int64(now.timeIntervalSince1970 * 1000)
        return TodoWidgetPayload(
            schemaVersion: TodoWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: nowMillis,
            incompleteCount: 3,
            completedCount: 2,
            sortModeRawValue: "date",
            tasks: [
                TodoWidgetTask(
                    id: "preview-1",
                    title: "提交高等数学本周作业",
                    dueAtEpochMillis: Int64(now.addingTimeInterval(3 * 3600).timeIntervalSince1970 * 1000),
                    importance: .high
                ),
                TodoWidgetTask(
                    id: "preview-2",
                    title: "图书馆归还参考书",
                    dueAtEpochMillis: Int64(now.addingTimeInterval(24 * 3600).timeIntervalSince1970 * 1000),
                    importance: .normal
                ),
                TodoWidgetTask(
                    id: "preview-3",
                    title: "整理物理实验预习笔记",
                    dueAtEpochMillis: nil,
                    importance: .low
                )
            ]
        )
    }
}

struct TodoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionWidgetKind.todo, provider: TodoWidgetTimelineProvider()) { entry in
            TodoWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.todo.title)
        .description("显示本机未完成待办、重要度与截止时间，点按直达待办。")
        .supportedFamilies(PocketWidget.todo.families)
    }
}

private struct TodoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodoWidgetEntry

    var body: some View {
        let model = TodoWidgetPresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .privacySensitive()
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: TodoWidgetPresentation) -> some View {
        switch family {
        case .accessoryRectangular:
            rectangularView(model)
        case .systemSmall:
            smallView(model)
        case .systemLarge:
            listView(model, maxRows: 6, showSummaryChip: true)
        default:
            listView(model, maxRows: 3, showSummaryChip: false)
        }
    }

    @ViewBuilder
    private func rectangularView(_ model: TodoWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("待办 · \(model.countLabel)")
                .font(.caption2.weight(.semibold))
                .widgetAccentable()
                .lineLimit(1)
            switch model.mode {
            case .tasks:
                let slice = model.visibleRows(limit: 2)
                ForEach(slice.rows) { row in
                    Text(row.isOverdue ? "! \(row.title)" : "• \(row.title)")
                        .font(.caption)
                        .lineLimit(1)
                }
            case .empty(let headline, _), .notSynced(let headline, _), .readFailed(let headline, _):
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func smallView(_ model: TodoWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .widgetAccentable()
                Text("待办")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 2)
                Text(model.incompleteCount.map { "\($0)" } ?? "—")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            switch model.mode {
            case .tasks:
                let slice = model.visibleRows(limit: 2)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(slice.rows) { row in
                        compactRowView(row)
                    }
                }
                Spacer(minLength: 2)
                if slice.overflow > 0 {
                    Text("还有 \(slice.overflow) 项")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            case .empty(let headline, let detail), .notSynced(let headline, let detail):
                Spacer(minLength: 2)
                Text(headline)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 2)
            case .readFailed(let headline, let detail):
                Spacer(minLength: 2)
                Text(headline)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func listView(_ model: TodoWidgetPresentation, maxRows: Int, showSummaryChip: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                    .widgetAccentable()
                Text("待办")
                    .font(.subheadline.weight(.bold))
                Text(model.countLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if showSummaryChip && model.overdueCount > 0 {
                    Text("\(model.overdueCount) 项已逾期")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
                if model.canCreateTask {
                    Link(destination: model.createURL) {
                        Image(systemName: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.blue)
                            .widgetAccentable()
                    }
                }
            }

            switch model.mode {
            case .tasks:
                let slice = model.visibleRows(limit: maxRows)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(slice.rows) { row in
                        Link(destination: row.deepLinkURL) {
                            detailedRowView(row)
                        }
                    }
                }
                Spacer(minLength: 0)
                if slice.overflow > 0 {
                    Text("还有 \(slice.overflow) 项")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .empty(let headline, let detail), .notSynced(let headline, let detail):
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.headline.weight(.bold))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            case .readFailed(let headline, let detail):
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.orange)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func compactRowView(_ row: TodoWidgetPresentation.Row) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(markerColor(for: row))
                .frame(width: 6, height: 6)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let deadline = row.deadlineLabel {
                    Text(deadline)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(row.isOverdue ? .red : .secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func detailedRowView(_ row: TodoWidgetPresentation.Row) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(markerColor(for: row))
                .frame(width: 3, height: row.deadlineLabel == nil ? 16 : 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(row.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if row.importance == .high {
                        Text("重要")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
                if let deadline = row.deadlineLabel {
                    Text(deadline)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(row.isOverdue ? .red : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
        }
    }

    private func markerColor(for row: TodoWidgetPresentation.Row) -> Color {
        if row.isOverdue { return .red }
        switch row.importance {
        case .high: return .orange
        case .normal: return .blue
        case .low: return .secondary.opacity(0.6)
        }
    }
}
