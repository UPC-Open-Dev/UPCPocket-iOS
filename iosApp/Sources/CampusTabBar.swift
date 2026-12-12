import SwiftUI

enum CampusTabDragMath {
    static func slotWidth(barWidth: CGFloat, horizontalInset: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let usableWidth = max(1, barWidth - horizontalInset * 2)
        return usableWidth / CGFloat(count)
    }

    static func slotIndex(forX x: CGFloat, barWidth: CGFloat, horizontalInset: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let width = slotWidth(barWidth: barWidth, horizontalInset: horizontalInset, count: count)
        let raw = Int(floor((x - horizontalInset) / max(1, width)))
        return min(count - 1, max(0, raw))
    }

    static func continuousProgress(forX x: CGFloat, barWidth: CGFloat, horizontalInset: CGFloat, count: Int) -> CGFloat {
        guard count > 1 else { return 0 }
        let width = max(1, slotWidth(barWidth: barWidth, horizontalInset: horizontalInset, count: count))
        let raw = (x - horizontalInset) / width - 0.5
        return rubberBand(raw, maxIndex: CGFloat(count - 1))
    }

    static func dragProgress(
        anchorProgress: CGFloat,
        translationX: CGFloat,
        barWidth: CGFloat,
        horizontalInset: CGFloat,
        count: Int
    ) -> CGFloat {
        guard count > 1 else { return 0 }
        let width = max(1, slotWidth(barWidth: barWidth, horizontalInset: horizontalInset, count: count))
        let raw = anchorProgress + translationX / width
        return rubberBand(raw, maxIndex: CGFloat(count - 1))
    }

    static func resolvedDropIndex(progress: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        guard progress.isFinite else { return 0 }
        return min(count - 1, max(0, Int(progress.rounded())))
    }

    static func pillCenterX(progress: CGFloat, barWidth: CGFloat, horizontalInset: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return barWidth / 2 }
        let width = slotWidth(barWidth: barWidth, horizontalInset: horizontalInset, count: count)
        return horizontalInset + (progress + 0.5) * width
    }

    private static func rubberBand(_ raw: CGFloat, maxIndex: CGFloat) -> CGFloat {
        if raw < 0 {
            return raw * 0.25
        }
        if raw > maxIndex {
            return maxIndex + (raw - maxIndex) * 0.25
        }
        return raw
    }
}

struct CampusTabBar: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    let selection: CampusDestination
    let select: (CampusDestination) -> Void

    @State private var dragProgress: CGFloat?
    @State private var anchorProgress: CGFloat?
    @State private var isLensLifted = false
    @State private var stretch: CGFloat = 0
    @State private var previousTranslationX: CGFloat = 0
    @State private var lastHapticSlot: Int?
    @GestureState private var tracking = false

    private let dragThreshold: CGFloat = 8
    private let barHeight: CGFloat = 60
    private let horizontalInset: CGFloat = 5
    private let pillHeight: CGFloat = 48

    var body: some View {
        let destinations = CampusDestination.allCases
        let count = destinations.count
        let selectedIndex = destinations.firstIndex(of: selection) ?? 0
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let accent = appearance.resolvedAccentColor
        let displayedProgress = dragProgress ?? CGFloat(selectedIndex)

        GeometryReader { proxy in
            let barWidth = proxy.size.width
            let slotWidth = CampusTabDragMath.slotWidth(
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )
            let pillWidth = min(max(slotWidth - 8, 54), 86)
            let firstSlotCenterX = horizontalInset + slotWidth / 2
            let centerX = CampusTabDragMath.pillCenterX(
                progress: displayedProgress,
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )

            ZStack(alignment: .leading) {
                dockBackground(transparent: transparent, barWidth: barWidth)

                if !isLensLifted || reduceMotion {
                    restingPill(
                        transparent: transparent,
                        accent: accent,
                        pillWidth: pillWidth
                    )
                    .offset(x: centerX - firstSlotCenterX)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.20), value: selection)
                    .position(x: firstSlotCenterX, y: barHeight / 2)
                }

                HStack(spacing: 0) {
                    ForEach(Array(destinations.enumerated()), id: \.element.id) { index, item in
                        let isSelected: Bool = if let dragProgress {
                            CampusTabDragMath.resolvedDropIndex(progress: dragProgress, count: count) == index
                        } else {
                            selection == item
                        }
                        tabItem(item: item, selected: isSelected, accent: accent, transparent: transparent)
                    }
                }
                .padding(.horizontal, horizontalInset)
                .frame(width: barWidth, height: barHeight)

                if isLensLifted && !reduceMotion {
                    liftedLens(
                        transparent: transparent,
                        accent: accent,
                        pillWidth: pillWidth
                    )
                    .position(x: centerX, y: barHeight / 2)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($tracking) { value, active, _ in
                        if abs(value.translation.width) > dragThreshold { active = true }
                    }
                    .onChanged { value in
                        handleDragChanged(
                            value,
                            barWidth: barWidth,
                            count: count,
                            selectedIndex: selectedIndex
                        )
                    }
                    .onEnded { value in
                        handleDragEnded(
                            value,
                            barWidth: barWidth,
                            count: count,
                            destinations: destinations
                        )
                    }
            )
        }
        .frame(maxWidth: 420)
        .frame(height: barHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
        .onChange(of: tracking) { _, active in
            if !active { resetDrag(animated: true) }
        }
        .onDisappear { resetDrag(animated: false) }
    }

    @ViewBuilder
    private func dockBackground(transparent: Bool, barWidth: CGFloat) -> some View {
        Capsule()
            .fill(Color.clear)
            .frame(width: barWidth, height: barHeight)
            .modifier(PocketSurface(shape: Capsule(), role: .dock, usesGlass: true))
            .shadow(
                color: .black.opacity(transparent ? (scheme == .dark ? 0.34 : 0.14) : (scheme == .dark ? 0.22 : 0.08)),
                radius: transparent ? 18 : 8,
                x: 0,
                y: transparent ? 8 : 3
            )
    }

    @ViewBuilder
    private func restingPill(transparent: Bool, accent: Color, pillWidth: CGFloat) -> some View {
        if transparent {
            let fill = accent.opacity(scheme == .dark ? 0.24 : 0.16)
            Capsule()
                .fill(fill)
                .frame(width: pillWidth, height: pillHeight)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(scheme == .dark ? 0.55 : 0.85),
                                accent.opacity(0.28),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.85
                    )
                }
        } else {
            let fill = appearance.resolvedSelectionColor.opacity(scheme == .dark ? 0.28 : 0.14)
            Capsule()
                .fill(fill)
                .frame(width: pillWidth, height: pillHeight)
                .overlay {
                    Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 0.85)
                }
        }
    }

    @ViewBuilder
    private func liftedLens(transparent: Bool, accent: Color, pillWidth: CGFloat) -> some View {
        let stretchAmount = abs(stretch)
        let scaleX = (transparent ? 1.15 : 1.06) + stretchAmount
        let scaleY = (transparent ? 1.12 : 1.06) - stretchAmount * 0.35

        Group {
            if #available(iOS 26.0, *), transparent {
                Capsule()
                    .fill(Color.clear)
                    .glassEffect(.clear.tint(accent.opacity(0.10)), in: Capsule())
            } else if transparent {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().fill(accent.opacity(scheme == .dark ? 0.14 : 0.10))
                    }
            } else {
                Capsule()
                    .fill(appearance.resolvedSelectionColor.opacity(scheme == .dark ? 0.34 : 0.18))
            }
        }
        .frame(width: pillWidth, height: pillHeight)
        .overlay {
            if transparent {
                Capsule().strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.88),
                            Color.white.opacity(0.22),
                            accent.opacity(0.32),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
            } else {
                Capsule().strokeBorder(accent.opacity(0.42), lineWidth: 1.0)
            }
        }
        .shadow(
            color: (transparent ? accent : Color.black).opacity(transparent ? (scheme == .dark ? 0.34 : 0.24) : 0.14),
            radius: transparent ? 14 : 8,
            x: 0,
            y: transparent ? 5 : 2
        )
        .scaleEffect(x: scaleX, y: scaleY)
        .offset(y: transparent ? -2 : -1)
    }

    private func tabItem(
        item: CampusDestination,
        selected: Bool,
        accent: Color,
        transparent: Bool
    ) -> some View {
        let foreground: Color = if selected {
            accent
        } else {
            transparent ? Color.primary.opacity(scheme == .dark ? 0.78 : 0.68) : Color.secondary
        }
        return Image(systemName: selected ? item.selectedIcon : item.icon)
            .font(.system(size: 23, weight: selected ? .semibold : .medium))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
            .accessibilityAction {
                PocketHaptics.selection()
                select(item)
            }
    }

    private func handleDragChanged(
        _ value: DragGesture.Value,
        barWidth: CGFloat,
        count: Int,
        selectedIndex: Int
    ) {
        if anchorProgress == nil {
            // A tap should never mount the lifted lens or update drag state.
            guard abs(value.translation.width) > dragThreshold else { return }
            let startSlot = CampusTabDragMath.slotIndex(
                forX: value.startLocation.x,
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )
            anchorProgress = startSlot == selectedIndex
                ? CGFloat(selectedIndex)
                : CampusTabDragMath.continuousProgress(
                    forX: value.startLocation.x,
                    barWidth: barWidth,
                    horizontalInset: horizontalInset,
                    count: count
                )
            previousTranslationX = value.translation.width
            lastHapticSlot = selectedIndex
            if !reduceMotion {
                withAnimation(PocketMotion.tactile) {
                    isLensLifted = true
                }
            }
        }

        guard let anchor = anchorProgress else { return }
        let nextProgress = CampusTabDragMath.dragProgress(
            anchorProgress: anchor,
            translationX: value.translation.width,
            barWidth: barWidth,
            horizontalInset: horizontalInset,
            count: count
        )
        let delta = value.translation.width - previousTranslationX
        previousTranslationX = value.translation.width
        let targetStretch = max(-0.12, min(0.12, delta * 0.008))
        let slot = CampusTabDragMath.resolvedDropIndex(progress: nextProgress, count: count)
        if slot != lastHapticSlot {
            lastHapticSlot = slot
            PocketHaptics.selection()
        }
        dragProgress = nextProgress
        stretch = reduceMotion ? 0 : targetStretch
    }

    private func handleDragEnded(
        _ value: DragGesture.Value,
        barWidth: CGFloat,
        count: Int,
        destinations: [CampusDestination]
    ) {
        let targetIndex: Int
        if let anchor = anchorProgress {
            let finalProgress = CampusTabDragMath.dragProgress(
                anchorProgress: anchor,
                translationX: value.translation.width,
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )
            targetIndex = CampusTabDragMath.resolvedDropIndex(progress: finalProgress, count: count)
            resetDrag(animated: true)
        } else {
            targetIndex = CampusTabDragMath.slotIndex(
                forX: value.location.x,
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )
            PocketHaptics.selection()
        }

        if destinations.indices.contains(targetIndex) {
            select(destinations[targetIndex])
        }
    }

    private func resetDrag(animated: Bool) {
        guard anchorProgress != nil else { return }
        anchorProgress = nil
        previousTranslationX = 0
        lastHapticSlot = nil
        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion || !animated) {
            dragProgress = nil
            isLensLifted = false
            stretch = 0
        }
    }
}
