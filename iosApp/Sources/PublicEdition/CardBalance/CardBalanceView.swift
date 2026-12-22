import Charts
import SwiftUI

struct CardBalanceView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(SchoolAccountModel.self) private var account
    let model: CardBalanceModel
    let openAccount: () -> Void

    @State private var range: BalanceChartRange = .month
    @State private var confirmClear = false

    var body: some View {
        PageScroll(maxWidth: 740) {
            VStack(alignment: .leading, spacing: 14) {
                ClosedSourceNotice()
                heroCard
                if model.gate == .ready {
                    trendCard
                }
                disclosureCard
            }
        }
        .navigationTitle("校园卡")
        .confirmationDialog("清除本机余额与曲线缓存？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除本机记录", role: .destructive) {
                Task { await model.clear() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅清除本机保存的余额快照和趋势记录，不影响校园卡实际账户。")
        }
        .task { await model.restore(account: account) }
        .onChange(of: account.revision) { _, _ in
            Task { await model.restore(account: account) }
        }
    }

    private var heroCard: some View {
        let shape = PocketStyle.continuous(PocketStyle.Radius.card)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                PocketIconBadge(icon: "creditcard.fill", tint: appearance.resolvedAccentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("校园卡总余额").font(.headline)
                    Text("本机余额快照与趋势")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            switch model.gate {
            case .ready:
                readyBalanceBody
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取学校账号状态…").font(.subheadline).foregroundStyle(.secondary)
                }
            case .missing:
                gatePrompt(
                    title: "需先保存学校账号",
                    detail: "校园卡余额查询会使用设置中保存的本人学号。保存后即可一键刷新余额并记录变化曲线。"
                )
            case .invalidStudentID:
                gatePrompt(
                    title: "账号格式不适用于一卡通查询",
                    detail: "当前保存的账号用户名不符合学号格式，可到学校账号设置核对。"
                )
            case .corrupted, .unavailable:
                gatePrompt(
                    title: "学校账号当前不可用",
                    detail: "请先在学校账号设置中确认或恢复钥匙串访问。"
                )
            }

            if let issue = model.issue {
                Text(issue)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(PocketSurface(shape: shape, fallback: .card, usesGlass: true))
        .background {
            if let bg = appearance.customCardBackgroundImage {
                GeometryReader { proxy in
                    Image(uiImage: bg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .opacity(appearance.customCardBackgroundOpacity)
                }
                .overlay {
                    let scrimColor = scheme == .dark ? Color.black : PocketStyle.card
                    let scrimOpacity = scheme == .dark
                        ? (reduceTransparency ? 0.56 : 0.34)
                        : (reduceTransparency ? 0.60 : 0.36)
                    scrimColor.opacity(scrimOpacity)
                }
                .clipShape(shape)
            }
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.14 : 0.06), radius: 12, x: 0, y: 4)
    }

    @ViewBuilder
    private var readyBalanceBody: some View {
        if let snap = model.snapshot {
            VStack(alignment: .leading, spacing: 10) {
                Text("¥\(snap.totalBalanceText)")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())

                GeometryReader { proxy in
                    let totalWidth = max(1, proxy.size.width)
                    let mainWidth = totalWidth * snap.mainRatio
                    HStack(spacing: 2) {
                        PocketStyle.continuous(PocketStyle.Radius.micro)
                            .fill(Color.blue)
                            .frame(width: max(0, mainWidth))
                        PocketStyle.continuous(PocketStyle.Radius.micro)
                            .fill(Color.teal.opacity(0.65))
                    }
                    .animation(PocketMotion.animation(PocketMotion.snappy, reduceMotion: reduceMotion), value: snap.mainRatio)
                }
                .frame(height: 8)
                .clipShape(PocketStyle.continuous(PocketStyle.Radius.micro))

                HStack {
                    Label("主余额 ¥\(snap.balanceText)", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                    Spacer()
                    Label("过渡余额 ¥\(snap.transitionText)", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.teal)
                }

                Text("更新于 \(snap.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(EditionViews.online ? "尚未查询余额，刷新后即可记录变化曲线。" : "本机尚无校园卡余额快照。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }

    }

    private func gatePrompt(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("前往学校账号设置", action: openAccount)
                    .pocketPrimaryButton()
            }
        }
    }

    private var trendCard: some View {
        let points = model.filteredHistory(for: range)
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("余额变化趋势").font(.headline)
                    Spacer()
                    if model.snapshot != nil || !model.history.isEmpty {
                        Button("清除记录", role: .destructive) {
                            confirmClear = true
                        }
                        .font(.caption)
                        .disabled(model.busy || model.refreshing)
                    }
                }

                Picker("时间范围", selection: $range) {
                    ForEach(BalanceChartRange.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                if points.count >= 2 {
                    let values = points.map(\.totalYuan)
                    let minY = values.min() ?? 0
                    let maxY = values.max() ?? 0
                    let span = max(maxY - minY, 1)
                    let lower = max(0, minY - span * 0.25)
                    let upper = maxY + span * 0.25

                    HStack(spacing: 14) {
                        statBadge(label: "区间最低", value: String(format: "¥%.2f", minY))
                        statBadge(label: "区间最高", value: String(format: "¥%.2f", maxY))
                        statBadge(label: "快照次数", value: "\(points.count) 次")
                    }

                    Chart(points) { point in
                        AreaMark(
                            x: .value("时间", point.fetchedAt),
                            yStart: .value("基线", lower),
                            yEnd: .value("余额", point.totalYuan)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.blue.opacity(0.28), Color.blue.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("时间", point.fetchedAt),
                            y: .value("余额", point.totalYuan)
                        )
                        .foregroundStyle(Color.blue)
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        PointMark(
                            x: .value("时间", point.fetchedAt),
                            y: .value("余额", point.totalYuan)
                        )
                        .foregroundStyle(Color.blue)
                        .symbolSize(28)
                    }
                    .chartYScale(domain: lower...upper)
                    .frame(height: 210)
                } else if let only = points.first {
                    Text("已记录 1 次余额快照（¥\(only.totalBalanceText)）。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    StatePanel(
                        title: "当前时间范围内暂无快照",
                        detail: "",
                        icon: "chart.xyaxis.line",
                        style: .row,
                        actionLabel: range != .all ? "查看全部" : nil
                    ) {
                        range = .all
                    }
                }
            }
        }
    }

    private func statBadge(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disclosureCard: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("数据与安全说明").font(.subheadline.weight(.semibold))
                Text("本机余额曲线最多保留 500 条已有快照，更换或删除学校账号时会自动清除。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
