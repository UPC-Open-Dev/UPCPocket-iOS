import SwiftUI

/// Delays showing a loading placeholder to avoid flicker on fast reads and holds it briefly once visible.
struct PocketDelayedLoader<Placeholder: View>: View {
    let isLoading: Bool
    var delayMs: UInt64 = 300
    var minimumVisibleMs: UInt64 = 500
    var reserveSpace: Bool = true
    @ViewBuilder let placeholder: () -> Placeholder

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var shownAt: Date?

    var body: some View {
        Group {
            if reserveSpace || visible {
                placeholder()
                    .opacity(visible ? 1 : 0)
                    .accessibilityHidden(!visible)
                    .animation(PocketMotion.animation(PocketMotion.reducedFade, reduceMotion: reduceMotion), value: visible)
            }
        }
        .task(id: isLoading) {
            if isLoading {
                guard !visible else { return }
                if delayMs > 0 {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                }
                guard !Task.isCancelled else { return }
                shownAt = .now
                visible = true
            } else {
                guard visible else { return }
                if let shownAt {
                    let elapsedMs = max(0, Date.now.timeIntervalSince(shownAt) * 1000)
                    let remainingMs = Double(minimumVisibleMs) - elapsedMs
                    if remainingMs > 0 {
                        try? await Task.sleep(for: .milliseconds(UInt64(remainingMs.rounded(.up))))
                    }
                }
                guard !Task.isCancelled else { return }
                visible = false
                shownAt = nil
            }
        }
    }
}

private struct PocketShimmerModifier: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(active && !reduceMotion && dimmed ? 0.48 : 1.0)
            .task(id: active && !reduceMotion) {
                guard active && !reduceMotion else {
                    dimmed = false
                    return
                }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.7)) {
                        dimmed.toggle()
                    }
                    try? await Task.sleep(for: .milliseconds(720))
                }
            }
    }
}

extension View {
    func pocketShimmer(active: Bool = true) -> some View {
        modifier(PocketShimmerModifier(active: active))
    }
}

struct PocketInlineBusy: View {
    let title: String

    var body: some View {
        HStack(spacing: PocketStyle.Space.xs) {
            ProgressView()
                .controlSize(.small)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, PocketStyle.Space.xxs)
    }
}

struct PocketAgendaSkeleton: View {
    var rows: Int = 2

    var body: some View {
        VStack(alignment: .leading, spacing: PocketStyle.Space.sm) {
            ForEach(0..<max(1, rows), id: \.self) { index in
                HStack(spacing: 10) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.24))
                        .frame(width: 4, height: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(index == 0 ? "高等数学与线性代数" : "大学物理实验")
                            .font(.headline)
                        Text("第 1–2 节 · 08:00–09:40")
                            .font(.subheadline)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .redacted(reason: .placeholder)
        .pocketShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载日程")
    }
}

struct PocketTimetableGridSkeleton: View {
    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: PocketStyle.Space.sm) {
                HStack {
                    Text("本机缓存 · 12月22日 08:00 同步")
                        .font(.subheadline)
                    Spacer()
                    Text("周网格  日列表")
                        .font(.caption)
                }
                VStack(spacing: PocketStyle.Space.xs) {
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 6) {
                            ForEach(0..<7, id: \.self) { col in
                                PocketStyle.continuous(PocketStyle.Radius.micro)
                                    .fill(Color.primary.opacity((row + col).isMultiple(of: 3) ? 0.10 : 0.04))
                                    .frame(height: 36)
                            }
                        }
                    }
                }
            }
            .redacted(reason: .placeholder)
            .pocketShimmer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载课表")
    }
}

struct PocketGradesSkeleton: View {
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: PocketStyle.Space.md) {
            PocketUniformGrid(mode: .fixed(textSize.isAccessibilitySize ? 1 : 2), spacing: PocketStyle.Space.sm) {
                ForEach(0..<4, id: \.self) { _ in
                    PocketCard(fillHeight: true, contentAlignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("3.85").font(.title2.bold())
                            Text("总 GPA").font(.subheadline.weight(.semibold))
                            Text("均分 88.50").font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                    }
                }
            }
            PocketCard {
                VStack(alignment: .leading, spacing: PocketStyle.Space.sm) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("90–100")
                                Spacer()
                                Text("12 门")
                            }
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 6)
                        }
                    }
                }
            }
        }
        .redacted(reason: .placeholder)
        .pocketShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载成绩")
    }
}

struct PocketListSkeleton: View {
    var rows: Int = 5

    var body: some View {
        VStack(spacing: PocketStyle.Space.xs) {
            ForEach(0..<max(1, rows), id: \.self) { index in
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(index.isMultiple(of: 2) ? "示例部门名称或标题" : "示例校园服务条目")
                            .font(.headline)
                        Text("辅助说明信息占位文本")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .redacted(reason: .placeholder)
        .pocketShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载列表")
    }
}
