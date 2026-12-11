import SwiftUI
import WidgetKit

struct PowerWidgetEntry: TimelineEntry {
    let date: Date
    let payload: PowerWidgetPayload?
}

struct PowerWidgetTimelineProvider: TimelineProvider {
    private let store = PowerWidgetStore()

    func placeholder(in context: Context) -> PowerWidgetEntry {
        PowerWidgetEntry(date: .now, payload: Self.placeholderPayload(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (PowerWidgetEntry) -> Void) {
        let now = Date.now
        let payload = store.load() ?? (context.isPreview ? Self.placeholderPayload(now: now) : nil)
        completion(PowerWidgetEntry(date: now, payload: payload))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PowerWidgetEntry>) -> Void) {
        let now = Date.now
        let payload = store.load()
        let schedule = PowerWidgetTimeline.entryDates(for: payload, from: now)
        let entries = schedule.entries.map { PowerWidgetEntry(date: $0, payload: payload) }
        completion(Timeline(entries: entries, policy: .after(schedule.reloadAfter)))
    }

    private static func placeholderPayload(now: Date) -> PowerWidgetPayload {
        PowerWidgetPayload(
            schemaVersion: PowerWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            building: "荟萃苑 12号楼",
            room: "305",
            kwh: "86.4",
            recordedAtEpochMillis: Int64(now.timeIntervalSince1970 * 1000),
            isQueried: true
        )
    }
}

struct PowerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionWidgetKind.power, provider: PowerWidgetTimelineProvider()) { entry in
            PowerWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.power.title)
        .description("显示常用校区上次查询或记录的宿舍房间、剩余电量与更新时间。")
        .supportedFamilies(PocketWidget.power.families)
    }
}

private struct PowerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PowerWidgetEntry

    var body: some View {
        let model = PowerWidgetPresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .privacySensitive()
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: PowerWidgetPresentation) -> some View {
        switch family {
        case .accessoryInline:
            inlineView(model)
        case .accessoryRectangular:
            rectangularView(model)
        case .systemMedium:
            mediumView(model)
        default:
            smallView(model)
        }
    }

    @ViewBuilder
    private func inlineView(_ model: PowerWidgetPresentation) -> some View {
        switch model.mode {
        case .reading(let reading):
            Label("\(reading.room) \(reading.kwh) kWh", systemImage: "bolt.fill")
        case .empty:
            Label("宿舍电量 · 尚未查询", systemImage: "bolt.fill")
        }
    }

    @ViewBuilder
    private func rectangularView(_ model: PowerWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch model.mode {
            case .reading(let reading):
                Text("\(reading.building) \(reading.room)")
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                    .lineLimit(1)
                Text("\(reading.kwh) kWh")
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                Text("\(reading.sourceLabel) · \(reading.updatedLabel)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .empty(let buildingLabel, let headline, let detail):
                Text(buildingLabel)
                    .font(.caption2.weight(.semibold))
                    .widgetAccentable()
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func smallView(_ model: PowerWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.mode {
            case .reading(let reading):
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reading.building)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(reading.room)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if reading.isLowPower {
                        Text("偏低")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    } else {
                        Image(systemName: "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .widgetAccentable()
                    }
                }
                Spacer(minLength: 2)
                kwhRow(reading.kwh, fontSize: 30)
                Spacer(minLength: 2)
                Text(reading.updatedLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            case .empty(let buildingLabel, let headline, let detail):
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(buildingLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Text(headline)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumView(_ model: PowerWidgetPresentation) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .widgetAccentable()
                    Text("\(entry.payload?.campusName ?? "唐岛湾")电量")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                switch model.mode {
                case .reading(let reading):
                    kwhRow(reading.kwh, fontSize: 32)
                    Spacer(minLength: 2)
                    Text(reading.updatedLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                case .empty(_, let headline, _):
                    Text(headline)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("暂无房间记录")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                switch model.mode {
                case .reading(let reading):
                    Text(reading.building)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("房间 \(reading.room)")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(reading.sourceLabel)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(.orange)
                        if reading.isLowPower {
                            Text("电量偏低")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("点按查询最新电量或估算充值")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                case .empty(let buildingLabel, _, let detail):
                    Text(buildingLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func kwhRow(_ kwh: String, fontSize: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(kwh)
                .font(.system(size: fontSize, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
            Text("kWh")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}
