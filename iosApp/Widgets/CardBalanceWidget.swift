import SwiftUI
import WidgetKit

struct CardBalanceWidgetEntry: TimelineEntry {
    let date: Date
    let payload: CardBalanceWidgetPayload?
}

struct CardBalanceWidgetTimelineProvider: TimelineProvider {
    private let store = CardBalanceWidgetStore()

    func placeholder(in context: Context) -> CardBalanceWidgetEntry {
        CardBalanceWidgetEntry(date: .now, payload: Self.placeholderPayload(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (CardBalanceWidgetEntry) -> Void) {
        let now = Date.now
        let payload = store.load() ?? (context.isPreview ? Self.placeholderPayload(now: now) : nil)
        completion(CardBalanceWidgetEntry(date: now, payload: payload))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CardBalanceWidgetEntry>) -> Void) {
        let now = Date.now
        let payload = store.load()
        let schedule = CardBalanceWidgetTimeline.entryDates(for: payload, from: now)
        let entries = schedule.entries.map { CardBalanceWidgetEntry(date: $0, payload: payload) }
        completion(Timeline(entries: entries, policy: .after(schedule.reloadAfter)))
    }

    private static func placeholderPayload(now: Date) -> CardBalanceWidgetPayload {
        let nowMillis = Int64(now.timeIntervalSince1970 * 1000)
        return CardBalanceWidgetPayload(
            schemaVersion: CardBalanceWidgetPayload.currentSchemaVersion,
            status: .ready,
            generatedAtEpochMillis: nowMillis,
            balanceCents: 14850,
            transitionCents: 2000,
            totalCents: 16850,
            balanceText: "148.50",
            transitionText: "20.00",
            totalBalanceText: "168.50",
            fetchedAtEpochMillis: nowMillis,
            recentTotalsCents: [18200, 17450, 16850]
        )
    }
}

struct CardBalanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CompanionWidgetKind.cardBalance, provider: CardBalanceWidgetTimelineProvider()) { entry in
            CardBalanceWidgetView(entry: entry)
        }
        .configurationDisplayName(PocketWidget.cardBalance.title)
        .description("显示校园卡总余额、过渡余额与最近更新时间。")
        .supportedFamilies(PocketWidget.cardBalance.families)
    }
}

private struct CardBalanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CardBalanceWidgetEntry

    var body: some View {
        let model = CardBalanceWidgetPresentation.build(from: entry.payload, now: entry.date)
        content(model)
            .privacySensitive()
            .widgetURL(model.deepLinkURL)
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func content(_ model: CardBalanceWidgetPresentation) -> some View {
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
    private func inlineView(_ model: CardBalanceWidgetPresentation) -> some View {
        switch model.mode {
        case .balance(let balance):
            Label("校园卡 ¥\(balance.totalText)", systemImage: "creditcard")
        case .state(let headline, _, _):
            Label("校园卡 · \(headline)", systemImage: "creditcard")
        }
    }

    @ViewBuilder
    private func rectangularView(_ model: CardBalanceWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("校园卡")
                .font(.caption2.weight(.semibold))
                .widgetAccentable()
            switch model.mode {
            case .balance(let balance):
                Text("¥\(balance.totalText)")
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                Text("过渡 \(balance.transitionText) · \(balance.updatedLabel)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .state(let headline, let detail, _):
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func smallView(_ model: CardBalanceWidgetPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(model, compact: true)
            Spacer(minLength: 2)
            switch model.mode {
            case .balance(let balance):
                VStack(alignment: .leading, spacing: 4) {
                    amountRow(balance.totalText, fontSize: 30)
                    Text("过渡余额 \(balance.transitionText) 元")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                HStack(spacing: 4) {
                    Text(balance.updatedLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let delta = balance.deltaText {
                        Text(delta)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(balance.isPositiveDelta ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
            case .state(let headline, let detail, let isWarning):
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(isWarning ? Color.orange : Color.primary)
                        .lineLimit(2)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func mediumView(_ model: CardBalanceWidgetPresentation) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                header(model, compact: false)
                Spacer(minLength: 2)
                switch model.mode {
                case .balance(let balance):
                    amountRow(balance.totalText, fontSize: 32)
                    Spacer(minLength: 2)
                    HStack(spacing: 6) {
                        Text(balance.updatedLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        if let delta = balance.deltaText {
                            Text(delta)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((balance.isPositiveDelta ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                                .foregroundStyle(balance.isPositiveDelta ? Color.green : Color.secondary)
                        }
                    }
                case .state(let headline, let detail, let isWarning):
                    Text(headline)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(isWarning ? Color.orange : Color.primary)
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                switch model.mode {
                case .balance(let balance):
                    Text("余额构成")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 5) {
                        breakdownRow(title: "主账户", value: "¥\(balance.balanceText)", dotColor: .blue)
                        breakdownRow(title: "过渡余额", value: "¥\(balance.transitionText)", dotColor: .teal)
                    }
                    balanceRatioBar(mainRatio: balance.mainRatio)
                    Spacer(minLength: 0)
                    Text(balance.isLowBalance ? "余额偏低，点按查看充值趋势" : "点按查看余额历史与官网流水")
                        .font(.caption2)
                        .foregroundStyle(balance.isLowBalance ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tertiary))
                        .lineLimit(1)
                case .state:
                    Text("校园卡直连")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("点按组件前往校园卡页刷新本人余额，或打开学校账号设置。")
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

    private func header(_ model: CardBalanceWidgetPresentation, compact: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "creditcard")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
                .widgetAccentable()
            Text("校园卡")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)
            if case .balance(let balance) = model.mode, balance.isLowBalance {
                Text(compact ? "偏低" : "余额偏低")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func amountRow(_ value: String, fontSize: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: fontSize, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
            Text("元")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private func breakdownRow(title: String, value: String, dotColor: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
        }
    }

    private func balanceRatioBar(mainRatio: Double) -> some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width)
            let clamped = min(1, max(0, mainRatio))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.teal.opacity(0.35))
                Capsule()
                    .fill(Color.blue)
                    .frame(width: width * clamped)
            }
        }
        .frame(height: 6)
        .widgetAccentable()
    }
}
