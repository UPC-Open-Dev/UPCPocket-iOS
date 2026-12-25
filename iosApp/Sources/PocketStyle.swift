import SwiftUI
import UIKit

enum PocketStyle {
    enum Radius {
        static let card: CGFloat = 24
        static let medium: CGFloat = 16
        static let control: CGFloat = 12
        static let nested: CGFloat = 8
        static let micro: CGFloat = 4
    }

    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
    }

    static func continuous(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    private static let lightBackground = UIColor(red: 0.94, green: 0.97, blue: 0.99, alpha: 1)
    private static let darkBackground = UIColor(red: 0.085, green: 0.085, blue: 0.09, alpha: 1)
    private static let darkCard = UIColor(red: 0.14, green: 0.14, blue: 0.145, alpha: 1)
    private static let lightAccent = UIColor(red: 0.10, green: 0.34, blue: 0.55, alpha: 1)
    private static let darkAccent = UIColor(red: 0.56, green: 0.79, blue: 1, alpha: 1)

    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? darkBackground : lightBackground
    })
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? darkCard : .white
    })
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? darkAccent : lightAccent
    })
}

struct PocketBackdrop: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let glow = appearance.accent == .blue ? Color.blue : appearance.resolvedAccentColor
        let secondaryGlow = appearance.accent.isIndigoLike ? Color.teal : Color.indigo
        ZStack {
            backdropBase(transparent: transparent)
            if let image = appearance.customBackgroundImage {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .opacity(appearance.customBackgroundOpacity)
                }
                .overlay {
                    let scrimColor = scheme == .dark ? Color.black : backdropBase(transparent: transparent)
                    let scrimOpacity: Double = if transparent {
                        scheme == .dark ? 0.22 : 0.18
                    } else {
                        scheme == .dark ? 0.44 : 0.40
                    }
                    scrimColor.opacity(scrimOpacity)
                }
                .transition(.opacity)
            } else if transparent {
                RadialGradient(
                    colors: [glow.opacity(scheme == .dark ? 0.28 : 0.26), .clear],
                    center: .topTrailing,
                    startRadius: 16,
                    endRadius: 460
                )
                RadialGradient(
                    colors: [secondaryGlow.opacity(scheme == .dark ? 0.20 : 0.18), .clear],
                    center: .bottomLeading,
                    startRadius: 16,
                    endRadius: 420
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func backdropBase(transparent: Bool) -> Color {
        if transparent {
            return scheme == .dark
                ? Color(red: 0.05, green: 0.07, blue: 0.11)
                : Color(red: 0.91, green: 0.95, blue: 0.99)
        }
        return scheme == .dark
            ? Color(red: 0.075, green: 0.078, blue: 0.086)
            : Color(red: 0.945, green: 0.949, blue: 0.962)
    }
}

private extension AppearanceAccent {
    var isIndigoLike: Bool { self == .purple }
}

struct PageScroll<Content: View>: View {
    var maxWidth: CGFloat = 1120
    var horizontalPadding: CGFloat = 20
    var verticalPadding: CGFloat = 16
    var isRootTab: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity)
                .background {
                    if isRootTab {
                        TabScrollAnchor().allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .contentMargins(.bottom, isRootTab ? 84 : 0, for: .scrollContent)
        .contentMargins(.bottom, isRootTab ? 84 : 0, for: .scrollIndicators)
        .background {
            if !isRootTab {
                PocketBackdrop()
            }
        }
    }
}

struct CampusPageTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title.weight(.bold))
            .accessibilityAddTraits(.isHeader)
    }
}

struct CampusIconButton: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let icon: String
    let label: String
    var tinted: Color? = nil
    var foreground: Color? = nil
    var spinning: Bool = false
    let action: () -> Void

    @State private var spinningAnim = false

    var body: some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let resolvedForeground = foreground ?? (tinted != nil ? Color.white : Color.primary)
        Button {
            PocketHaptics.impactLight()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(resolvedForeground)
                .rotationEffect(.degrees(spinningAnim ? 360 : 0))
                .animation(
                    spinningAnim
                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                        : .easeOut(duration: 0.2),
                    value: spinningAnim
                )
                .frame(width: 48, height: 48)
                .modifier(PocketSurface(shape: Circle(), role: .control, tint: tinted, interactive: true, usesGlass: true))
                .shadow(
                    color: .black.opacity(transparent ? (scheme == .dark ? 0.24 : 0.10) : (scheme == .dark ? 0.16 : 0.05)),
                    radius: transparent ? 10 : 4,
                    x: 0,
                    y: transparent ? 3 : 1
                )
                .contentShape(Circle())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.94))
        .accessibilityLabel(label)
        .onChange(of: spinning, initial: true) { _, active in
            spinningAnim = active && !reduceMotion
        }
    }
}

struct CampusWeekStrip: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace
    let days: [String]
    let selection: String?
    var marked: Set<String> = []
    var today: String? = nil
    let select: (String) -> Void

    var body: some View {
        if textSize.isAccessibilitySize {
            scrollingDays
        } else {
            ViewThatFits(in: .horizontal) {
                dayRow(expands: true)
                scrollingDays
            }
        }
    }

    private var scrollingDays: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) { dayRow(expands: false) }
                .scrollIndicators(.hidden)
                .pocketHorizontalScrollFade()
                .onChange(of: selection, initial: true) { _, day in
                    if let day {
                        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                            proxy.scrollTo(day, anchor: .center)
                        }
                    }
                }
        }
    }

    private func dayRow(expands: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(days, id: \.self) { day in
                let selected = selection == day
                let isToday = today == day
                let hasSchedule = marked.contains(day)
                Button {
                    PocketHaptics.selection()
                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                        select(day)
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text(Int(day.suffix(2)).map { String($0) } ?? day)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(CampusClock.weekday(day).dropFirst())
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Circle()
                            .fill(hasSchedule ? (selected ? Color.white : appearance.resolvedAccentColor) : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(minWidth: expands ? 32 : 44, maxWidth: expands ? .infinity : nil, minHeight: 52)
                    .background {
                        if selected {
                            PocketStyle.continuous(PocketStyle.Radius.control)
                                .fill(appearance.resolvedSelectionColor)
                                .matchedGeometryEffect(id: "weekStripSelection", in: selectionNamespace)
                        } else if isToday {
                            PocketStyle.continuous(PocketStyle.Radius.control)
                                .strokeBorder(appearance.resolvedAccentColor.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .contentShape(PocketStyle.continuous(PocketStyle.Radius.control))
                }
                .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96, pressedOpacity: 0.95))
                .accessibilityLabel(CampusClock.longDate(day))
                .accessibilityValue(hasSchedule ? "有安排" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(day)
            }
        }
    }
}

enum PocketSurfaceFallback {
    case card, material, clear
}

enum PocketSurfaceRole {
    case card, control, dock
}

private struct PocketGlassGroup: ViewModifier {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        if #available(iOS 26.0, *), transparent {
            // The smallest control gap is 5 points, so adjacent shapes stay distinct at rest.
            GlassEffectContainer(spacing: 4) { content }
        } else {
            content
        }
    }
}

struct PocketHorizontalScrollFade: ViewModifier {
    var fadeWidth: CGFloat = 18
    @State private var canScrollLeading = false
    @State private var canScrollTrailing = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: EdgeScrollState.self) { geometry in
                    let minOffset = -geometry.contentInsets.leading
                    let maxOffset = max(minOffset, geometry.contentSize.width - geometry.containerSize.width + geometry.contentInsets.trailing)
                    return EdgeScrollState(
                        leading: geometry.contentOffset.x > minOffset + 4,
                        trailing: geometry.contentOffset.x < maxOffset - 4
                    )
                } action: { _, state in
                    canScrollLeading = state.leading
                    canScrollTrailing = state.trailing
                }
                .mask {
                    GeometryReader { proxy in
                        let width = max(1, proxy.size.width)
                        let leadingStop = canScrollLeading ? min(0.25, fadeWidth / width) : 0
                        let trailingStop = canScrollTrailing ? min(0.25, fadeWidth / width) : 0
                        LinearGradient(
                            stops: [
                                .init(color: canScrollLeading ? .clear : .black, location: 0),
                                .init(color: .black, location: leadingStop),
                                .init(color: .black, location: 1 - trailingStop),
                                .init(color: canScrollTrailing ? .clear : .black, location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                }
        } else {
            content
        }
    }

    private struct EdgeScrollState: Equatable {
        let leading: Bool
        let trailing: Bool
    }
}

extension View {
    func pocketGlassGroup() -> some View {
        modifier(PocketGlassGroup())
    }

    func pocketHorizontalScrollFade(fadeWidth: CGFloat = 18) -> some View {
        modifier(PocketHorizontalScrollFade(fadeWidth: fadeWidth))
    }
}

struct PocketSurface<Surface: InsettableShape>: ViewModifier {
    let shape: Surface
    var role: PocketSurfaceRole = .card
    var fallback: PocketSurfaceFallback = .material
    var tint: Color? = nil
    var interactive: Bool = false
    var usesGlass = true
    var showsBorder = true

    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let activeGlass = transparent && usesGlass
        Group {
            if #available(iOS 26.0, *), activeGlass {
                content
                    .glassEffect(resolvedNativeGlass(), in: shape)
            } else {
                content
                    .background { fallbackSurface(activeGlass: activeGlass) }
            }
        }
        .overlay {
            if showsBorder {
                specularBorder(transparent: activeGlass)
            }
        }
    }

    @available(iOS 26.0, *)
    private func resolvedNativeGlass() -> Glass {
        let resolvedTint: Color = if let tint {
            tint
        } else {
            switch role {
            case .card:
                if appearance.hasCustomBackground {
                    scheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.46)
                } else {
                    scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.30)
                }
            case .control:
                scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.22)
            case .dock:
                scheme == .dark ? Color(white: 0.12).opacity(0.42) : Color.white.opacity(0.26)
            }
        }
        let base = Glass.clear.tint(resolvedTint)
        return interactive ? base.interactive() : base
    }

    @ViewBuilder
    private func fallbackSurface(activeGlass: Bool) -> some View {
        if !activeGlass {
            shape.fill(resolvedSolidFill())
        } else {
            switch role {
            case .card:
                shape.fill(.ultraThinMaterial)
                    .overlay {
                        if let tint {
                            shape.fill(tint)
                        } else {
                            let overlayOpacity = appearance.hasCustomBackground
                                ? (scheme == .dark ? 0.36 : 0.48)
                                : (scheme == .dark ? 0.26 : 0.36)
                            shape.fill(PocketStyle.card.opacity(overlayOpacity))
                        }
                    }
            case .control:
                shape.fill(.ultraThinMaterial)
                    .overlay {
                        shape.fill(tint ?? Color.white.opacity(scheme == .dark ? 0.08 : 0.22))
                    }
            case .dock:
                shape.fill(.ultraThinMaterial)
                    .overlay {
                        shape.fill(tint ?? (scheme == .dark ? Color(white: 0.12).opacity(0.36) : Color.white.opacity(0.26)))
                    }
            }
        }
    }

    private func resolvedSolidFill() -> Color {
        if let tint { return tint }
        if !usesGlass && appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) && appearance.hasCustomBackground {
            return PocketStyle.card.opacity(scheme == .dark ? 0.80 : 0.84)
        }
        return PocketStyle.card
    }

    @ViewBuilder
    private func specularBorder(transparent: Bool) -> some View {
        if transparent {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(scheme == .dark ? 0.38 : 0.85),
                        Color.white.opacity(scheme == .dark ? 0.08 : 0.18),
                        (tint ?? appearance.resolvedAccentColor).opacity(scheme == .dark ? 0.24 : 0.16),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.9
            )
        } else {
            shape.strokeBorder(
                Color.primary.opacity(scheme == .dark ? 0.12 : 0.09),
                lineWidth: 0.75
            )
        }
    }
}

struct VerificationOverlay: View {
    let title: String

    var body: some View {
        ZStack {
            PocketStyle.card
            ProgressView(title)
                .padding(16)
                .modifier(PocketSurface(shape: PocketStyle.continuous(PocketStyle.Radius.control), role: .card))
        }
        .contentShape(Rectangle())
    }
}

struct PocketCard<Content: View>: View {
    var usesGlass = true
    var fillHeight = false
    var contentAlignment: Alignment = .leading
    @ViewBuilder var content: () -> Content
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    private let shape = PocketStyle.continuous(PocketStyle.Radius.card)

    var body: some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency) && usesGlass
        content()
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: contentAlignment)
            .padding(16)
            .modifier(PocketSurface(shape: shape, role: .card, fallback: .card, usesGlass: usesGlass))
            .shadow(
                color: .black.opacity(transparent ? (scheme == .dark ? 0.22 : 0.08) : (scheme == .dark ? 0.14 : 0.04)),
                radius: transparent ? 14 : 4,
                x: 0,
                y: transparent ? 6 : 1
            )
    }
}

enum PocketUniformGridMath {
    enum ColumnMode: Equatable {
        case fixed(Int)
        case adaptive(minimum: CGFloat)
    }

    static func columns(width: CGFloat, spacing: CGFloat, mode: ColumnMode) -> Int {
        switch mode {
        case .fixed(let count):
            return max(1, count)
        case .adaptive(let minimum):
            let usableWidth = max(0, width)
            let itemStep = max(1, minimum) + max(0, spacing)
            return max(1, Int(floor((usableWidth + max(0, spacing)) / itemStep + 1e-6)))
        }
    }

    static func rowHeights(_ heights: [CGFloat], columns: Int, minimumRowHeight: CGFloat = 0) -> [CGFloat] {
        guard columns > 0, !heights.isEmpty else { return [] }
        return stride(from: 0, to: heights.count, by: columns).map { start in
            let end = min(start + columns, heights.count)
            return max(minimumRowHeight, heights[start..<end].max() ?? 0)
        }
    }
}

/// Arranges cards in a responsive multi-column grid while giving every cell in a row the same height.
struct PocketUniformGrid: Layout {
    let mode: PocketUniformGridMath.ColumnMode
    var spacing: CGFloat = 10
    var minimumRowHeight: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 380
        let metrics = measure(width: width, subviews: subviews)
        let totalHeight = metrics.heights.reduce(0, +) + spacing * CGFloat(max(0, metrics.heights.count - 1))
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let metrics = measure(width: bounds.width, subviews: subviews)
        var top = bounds.minY
        for (row, height) in metrics.heights.enumerated() {
            let start = row * metrics.columns
            let end = min(start + metrics.columns, subviews.count)
            for index in start..<end {
                let col = index - start
                let left = bounds.minX + CGFloat(col) * (metrics.cellWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: left, y: top),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: metrics.cellWidth, height: height)
                )
            }
            top += height + spacing
        }
    }

    private func measure(width: CGFloat, subviews: Subviews) -> (columns: Int, cellWidth: CGFloat, heights: [CGFloat]) {
        let columns = PocketUniformGridMath.columns(width: width, spacing: spacing, mode: mode)
        let cellWidth = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        let measured = subviews.map { $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }
        let heights = PocketUniformGridMath.rowHeights(measured, columns: columns, minimumRowHeight: minimumRowHeight)
        return (columns, cellWidth, heights)
    }
}

struct PocketIconBadge: View {
    let icon: String
    var tint: Color? = nil
    @Environment(\.appearance) private var appearance
    var size: CGFloat = 36

    var body: some View {
        let tint = tint ?? appearance.resolvedAccentColor
        return Image(systemName: icon)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                tint.opacity(0.13),
                in: PocketStyle.continuous(size <= 32 ? PocketStyle.Radius.nested : PocketStyle.Radius.control)
            )
            .accessibilityHidden(true)
    }
}

struct PocketChip: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let title: String
    let selected: Bool
    var expands = false
    var horizontalPadding: CGFloat = 10
    var monospacedDigits = false
    let action: () -> Void

    var body: some View {
        let tint = appearance.resolvedAccentColor
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let chipTint: Color? = if transparent {
            selected ? tint.opacity(scheme == .dark ? 0.36 : 0.24) : nil
        } else {
            selected ? tint.opacity(scheme == .dark ? 0.26 : 0.16) : PocketStyle.card
        }
        Button {
            PocketHaptics.selection()
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                action()
            }
        } label: {
            Text(title)
                .font(monospacedDigits ? .subheadline.weight(.semibold).monospacedDigit() : .subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .foregroundStyle(selected ? tint : Color.primary)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: expands ? .infinity : nil, minHeight: 44)
                .modifier(PocketSurface(
                    shape: Capsule(),
                    role: .control,
                    tint: chipTint,
                    interactive: true,
                    usesGlass: true,
                    showsBorder: false
                ))
                .overlay {
                    if transparent {
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [
                                    selected ? tint.opacity(0.75) : Color.white.opacity(scheme == .dark ? 0.38 : 0.85),
                                    Color.white.opacity(scheme == .dark ? 0.08 : 0.18),
                                    (selected ? tint : Color.primary).opacity(selected ? 0.40 : 0.10),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: selected ? 1.0 : 0.85
                        )
                    } else {
                        Capsule().strokeBorder(
                            selected ? tint.opacity(0.65) : Color.primary.opacity(0.10),
                            lineWidth: selected ? 1.1 : 0.75
                        )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum PocketButtonProminence {
    case primary, secondary
}

struct PocketActionButtonStyle<Surface: InsettableShape>: ButtonStyle {
    var prominence: PocketButtonProminence
    var shape: Surface
    var tintOverride: Color? = nil

    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let accent = tintOverride ?? appearance.resolvedAccentColor
        let selectionFill = tintOverride ?? appearance.resolvedSelectionColor
        let foreground: Color = switch prominence {
        case .primary: .white
        case .secondary: accent
        }
        let surfaceTint: Color = switch prominence {
        case .primary:
            transparent
                ? accent.opacity(scheme == .dark ? 0.72 : 0.78)
                : selectionFill
        case .secondary:
            transparent
                ? (scheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.24))
                : PocketStyle.card
        }
        let pressed = configuration.isPressed
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .modifier(PocketSurface(
                shape: shape,
                role: .control,
                tint: surfaceTint,
                interactive: true,
                usesGlass: true,
                showsBorder: false
            ))
            .overlay {
                if transparent {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(prominence == .primary ? 0.58 : (scheme == .dark ? 0.42 : 0.88)),
                                Color.white.opacity(0.10),
                                (prominence == .primary ? accent : Color.primary).opacity(prominence == .primary ? 0.35 : 0.14),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
                } else {
                    shape.strokeBorder(
                        prominence == .primary
                            ? selectionFill.opacity(0.25)
                            : Color.primary.opacity(scheme == .dark ? 0.16 : 0.12),
                        lineWidth: 0.85
                    )
                }
            }
            .shadow(
                color: (prominence == .primary && transparent)
                    ? accent.opacity(scheme == .dark ? 0.28 : 0.22)
                    : .black.opacity(transparent ? (scheme == .dark ? 0.22 : 0.08) : (scheme == .dark ? 0.14 : 0.04)),
                radius: transparent ? 10 : 4,
                x: 0,
                y: transparent ? 4 : 1
            )
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(isEnabled ? (pressed ? 0.92 : 1.0) : 0.48)
            .animation(PocketMotion.animation(PocketMotion.tactile, reduceMotion: reduceMotion), value: pressed)
    }
}

extension View {
    func pocketPrimaryButton(tint: Color? = nil) -> some View {
        buttonStyle(PocketActionButtonStyle(prominence: .primary, shape: Capsule(), tintOverride: tint))
    }

    func pocketPrimaryButton<S: InsettableShape>(shape: S, tint: Color? = nil) -> some View {
        buttonStyle(PocketActionButtonStyle(prominence: .primary, shape: shape, tintOverride: tint))
    }

    func pocketSecondaryButton(tint: Color? = nil) -> some View {
        buttonStyle(PocketActionButtonStyle(prominence: .secondary, shape: Capsule(), tintOverride: tint))
    }

    func pocketSecondaryButton<S: InsettableShape>(shape: S, tint: Color? = nil) -> some View {
        buttonStyle(PocketActionButtonStyle(prominence: .secondary, shape: shape, tintOverride: tint))
    }
}

struct StatePanel: View {
    enum Style {
        case card, embedded, row
    }

    let title: String
    let detail: String
    var icon = "info.circle"
    var style: Style = .card
    var actionLabel: String?
    var isPrimaryAction = false
    var secondaryActionLabel: String?
    var action: (() -> Void)?
    var secondaryAction: (() -> Void)?

    var body: some View {
        switch style {
        case .card:
            PocketCard { panelContent }
        case .embedded:
            panelContent
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PocketStyle.Space.sm)
                .background(
                    Color.primary.opacity(0.04),
                    in: PocketStyle.continuous(PocketStyle.Radius.nested)
                )
        case .row:
            HStack(spacing: PocketStyle.Space.xs) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let actionLabel, let action {
                    Button(actionLabel, action: action)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.vertical, PocketStyle.Space.xxs)
        }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if style == .card {
                    PocketIconBadge(icon: icon)
                } else {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .font(style == .card ? .headline : .subheadline.weight(.semibold))
            if !detail.isEmpty {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if actionLabel != nil || secondaryActionLabel != nil {
                HStack(spacing: PocketStyle.Space.xs) {
                    if let actionLabel, let action {
                        if isPrimaryAction {
                            Button(actionLabel, action: action)
                                .pocketPrimaryButton()
                        } else {
                            Button(actionLabel, action: action)
                                .pocketSecondaryButton()
                        }
                    }
                    if let secondaryActionLabel, let secondaryAction {
                        Button(secondaryActionLabel, action: secondaryAction)
                            .pocketSecondaryButton()
                    }
                }
            }
        }
    }
}

struct BusyPanel: View {
    let title: String
    var embedded = false

    var body: some View {
        PocketDelayedLoader(isLoading: true) {
            if embedded {
                PocketInlineBusy(title: title)
            } else {
                PocketCard {
                    PocketInlineBusy(title: title)
                }
            }
        }
    }
}

struct CourseRow: View {
    @Environment(\.appearance) private var appearance
    let course: CourseMeeting
    let time: BellTime?

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(CoursePalette.color(for: course, palette: appearance.palette))
                .frame(width: 4, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(course.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if course.isCustom {
                        Text("自建")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(appearance.resolvedAccentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(appearance.resolvedAccentColor)
                    }
                }
                Text([course.periods, time?.label ?? "时间待确认"].joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(appearance.resolvedAccentColor)
                if let location = course.location {
                    Label(location, systemImage: "mappin")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
