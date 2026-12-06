import SwiftUI
import UIKit

enum PocketStyle {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.085, green: 0.085, blue: 0.09, alpha: 1)
            : UIColor(red: 0.94, green: 0.97, blue: 0.99, alpha: 1)
    })
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.14, green: 0.14, blue: 0.145, alpha: 1)
            : .white
    })
    static let accent = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.56, green: 0.79, blue: 1, alpha: 1)
        }
        return UIColor(red: 0.10, green: 0.34, blue: 0.55, alpha: 1)
    })
}

struct PocketBackdrop: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let glow = appearance.accent == .blue ? Color.blue : appearance.resolvedAccentColor
        ZStack {
            PocketStyle.background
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
                    let scrimColor = scheme == .dark ? Color.black : PocketStyle.background
                    let scrimOpacity = scheme == .dark
                        ? (reduceTransparency ? 0.54 : 0.30)
                        : (reduceTransparency ? 0.58 : 0.34)
                    scrimColor.opacity(scrimOpacity)
                }
                .transition(.opacity)
            }
            if scheme == .light {
                RadialGradient(colors: [glow.opacity(appearance.hasCustomBackground ? 0.06 : 0.10), .clear],
                               center: .topTrailing,
                               startRadius: 12,
                               endRadius: 460)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct PageScroll<Content: View>: View {
    var maxWidth: CGFloat = 1120
    var horizontalPadding: CGFloat = 20
    var verticalPadding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            pageContent
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity)
        }
        .background { PocketBackdrop() }
    }

    @ViewBuilder
    private var pageContent: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { content() }
        } else {
            content()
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
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            PocketHaptics.impactLight()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 48, height: 48)
                .modifier(PocketSurface(shape: Circle(), fallback: .card, usesGlass: false))
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.07)) }
                .contentShape(Circle())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.94))
        .accessibilityLabel(label)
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
                        Text(CampusClock.weekday(day).dropFirst())
                            .font(.caption.weight(.medium))
                        Circle()
                            .fill(hasSchedule ? (selected ? Color.white : appearance.resolvedAccentColor) : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(minWidth: expands ? 32 : 44, maxWidth: expands ? .infinity : nil, minHeight: 52)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(appearance.resolvedSelectionColor)
                                .matchedGeometryEffect(id: "weekStripSelection", in: selectionNamespace)
                        } else if isToday {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(appearance.resolvedAccentColor.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14))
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

struct PocketSurface<Surface: Shape>: ViewModifier {
    let shape: Surface
    var fallback: PocketSurfaceFallback = .material
    var usesGlass = true
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        if #available(iOS 26.0, *) {
            content
                .background { legacyBackground(transparent: transparent, native: usesGlass && transparent) }
                .glassEffect(usesGlass && transparent ? .regular : .identity, in: shape)
        } else {
            content.background { legacyBackground(transparent: transparent, native: false) }
        }
    }

    @ViewBuilder
    private func legacyBackground(transparent: Bool, native: Bool) -> some View {
        if !transparent {
            shape.fill(PocketStyle.card)
        } else if !native {
            switch fallback {
            case .card:
                shape.fill(.thinMaterial)
                    .overlay { shape.fill(PocketStyle.card.opacity(scheme == .dark ? 0.60 : 0.72)) }
            case .material:
                shape.fill(.regularMaterial)
            case .clear:
                Color.clear
            }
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
                .modifier(PocketSurface(shape: RoundedRectangle(cornerRadius: 12)))
        }
        .contentShape(Rectangle())
    }
}

struct PocketCard<Content: View>: View {
    var usesGlass = true
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    private let shape = RoundedRectangle(cornerRadius: 22)

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .modifier(PocketSurface(shape: shape, fallback: .card, usesGlass: usesGlass))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            scheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08),
                            Color.primary.opacity(0.06),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.14 : 0.06), radius: 12, x: 0, y: 4)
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
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.32))
            .accessibilityHidden(true)
    }
}

struct PocketChip: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let selected: Bool
    var expands = false
    let action: () -> Void

    var body: some View {
        let tint = appearance.resolvedAccentColor
        Button {
            PocketHaptics.selection()
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                action()
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? tint : Color.primary)
                .padding(.horizontal, 9)
                .frame(maxWidth: expands ? .infinity : nil, minHeight: 44)
                .background(selected ? tint.opacity(0.15) : PocketStyle.card, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? tint.opacity(0.55) : Color.primary.opacity(0.08)) }
                .contentShape(Capsule())
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct StatePanel: View {
    let title: String
    let detail: String
    var icon = "info.circle"
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    PocketIconBadge(icon: icon)
                    Text(title)
                }
                .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let actionLabel, let action {
                    Button(actionLabel, action: action)
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

struct BusyPanel: View {
    let title: String

    var body: some View {
        PocketCard {
            ProgressView {
                Text(title).font(.subheadline)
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
                Text(course.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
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
