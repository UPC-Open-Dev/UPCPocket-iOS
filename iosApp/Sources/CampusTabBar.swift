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

    static func rubberBand(_ raw: CGFloat, maxIndex: CGFloat) -> CGFloat {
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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    let tabs: CampusRootTabs
    var chrome: CampusTabChromeState = CampusTabChromeState()
    private var selection: CampusDestination { tabs.selection }
    let select: (CampusDestination) -> Void

    private struct DragPreview {
        let anchor: CGFloat
        let progress: CGFloat
        let translationX: CGFloat
        let stretch: CGFloat
        let slot: Int
    }

    @GestureState private var dragPreview: DragPreview?

    private let dragThreshold: CGFloat = 8
    private let barHeight: CGFloat = 58
    private let horizontalInset: CGFloat = 5
    private let pillHeight: CGFloat = 46

    var body: some View {
        let destinations = tabs.destinations
        let count = destinations.count
        let selectedIndex = destinations.firstIndex(of: selection) ?? 0
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let accent = appearance.resolvedAccentColor
        let pagerProgress = chrome.liveProgress
        let displayedProgress = dragPreview?.progress ?? pagerProgress ?? CGFloat(selectedIndex)
        let activeSlot = dragPreview?.slot
            ?? (pagerProgress.map { CampusTabDragMath.resolvedDropIndex(progress: $0, count: count) } ?? selectedIndex)

        GeometryReader { proxy in
            let barWidth = proxy.size.width
            let slotWidth = CampusTabDragMath.slotWidth(
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )
            let pillWidth = min(max(slotWidth - 6, 48), 86)
            let firstSlotCenterX = horizontalInset + slotWidth / 2
            let centerX = CampusTabDragMath.pillCenterX(
                progress: displayedProgress,
                barWidth: barWidth,
                horizontalInset: horizontalInset,
                count: count
            )

            ZStack(alignment: .leading) {
                dockBackground(transparent: transparent, barWidth: barWidth)

                // Keep the pill's position across interruption. Only the lifted overlay needs glass.
                restingPill(transparent: transparent, accent: accent, pillWidth: pillWidth)
                    .opacity(dragPreview == nil || reduceMotion ? 1 : 0)
                    .offset(x: centerX - firstSlotCenterX)
                    .animation(reduceMotion || pagerProgress != nil || dragPreview != nil ? nil : .smooth(duration: 0.20),
                               value: selection)
                    .position(x: firstSlotCenterX, y: barHeight / 2)

                HStack(spacing: 0) {
                    ForEach(Array(destinations.enumerated()), id: \.element.id) { index, item in
                        let isSelected = activeSlot == index
                        tabItem(item: item, selected: isSelected, accent: accent, transparent: transparent)
                    }
                }
                .padding(.horizontal, horizontalInset)
                .frame(width: barWidth, height: barHeight)

                if let dragPreview, !reduceMotion {
                    liftedLens(
                        transparent: transparent,
                        accent: accent,
                        pillWidth: pillWidth, stretch: dragPreview.stretch
                    )
                    .position(x: centerX, y: barHeight / 2)
                    .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : (dragPreview == nil ? PocketMotion.snappy : PocketMotion.tactile),
                       value: dragPreview == nil)
            .contentShape(Capsule())
            .gesture(tabDragGesture(barWidth: barWidth, destinations: destinations, selectedIndex: selectedIndex))
        }
        .frame(maxWidth: 420)
        .frame(height: barHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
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
            let fill = scheme == .dark ? Color.black.opacity(0.34) : accent.opacity(0.16)
            Capsule()
                .fill(fill)
                .frame(width: pillWidth, height: pillHeight)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(scheme == .dark ? 0.10 : 0.80),
                                (scheme == .dark ? Color.white.opacity(0.04) : accent.opacity(0.24)),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                }
        } else {
            let fill = scheme == .dark
                ? Color.black.opacity(0.34)
                : appearance.resolvedSelectionColor.opacity(0.14)
            Capsule()
                .fill(fill)
                .frame(width: pillWidth, height: pillHeight)
                .overlay {
                    Capsule().strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.10) : accent.opacity(0.30),
                        lineWidth: 0.75
                    )
                }
        }
    }

    @ViewBuilder
    private func liftedLens(transparent: Bool, accent: Color, pillWidth: CGFloat, stretch: CGFloat) -> some View {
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
            .font(.system(size: 21, weight: selected ? .semibold : .regular))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selection == item ? [.isButton, .isSelected] : [.isButton])
            .accessibilityAction {
                PocketHaptics.selection()
                select(item)
            }
    }

    private func tabDragGesture(
        barWidth: CGFloat,
        destinations: [CampusDestination],
        selectedIndex: Int
    ) -> some Gesture {
        let count = destinations.count
        // Set only during this gesture. SwiftUI resets the preview on cancellation as well as completion.
        return DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($dragPreview) { value, preview, _ in
                guard let anchor = preview?.anchor ?? dragAnchor(
                    for: value, barWidth: barWidth, count: count, selectedIndex: selectedIndex
                ) else { return }
                let translationX = value.translation.width
                let progress = CampusTabDragMath.dragProgress(
                    anchorProgress: anchor,
                    translationX: translationX,
                    barWidth: barWidth,
                    horizontalInset: horizontalInset,
                    count: count
                )
                let slot = CampusTabDragMath.resolvedDropIndex(progress: progress, count: count)
                let delta = translationX - (preview?.translationX ?? translationX)
                if slot != (preview?.slot ?? selectedIndex) {
                    PocketHaptics.selection()
                }
                preview = DragPreview(
                    anchor: anchor, progress: progress, translationX: translationX,
                    stretch: reduceMotion ? 0 : max(-0.12, min(0.12, delta * 0.008)), slot: slot
                )
            }
            .onEnded { value in
                // A held drag can still deliver its end event after the scene loses focus.
                guard scenePhase == .active else { return }
                let targetIndex: Int
                if let anchor = dragPreview?.anchor ?? dragAnchor(
                    for: value, barWidth: barWidth, count: count, selectedIndex: selectedIndex
                ) {
                    let progress = CampusTabDragMath.dragProgress(
                        anchorProgress: anchor,
                        translationX: value.translation.width,
                        barWidth: barWidth,
                        horizontalInset: horizontalInset,
                        count: count
                    )
                    targetIndex = CampusTabDragMath.resolvedDropIndex(progress: progress, count: count)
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
    }

    private func dragAnchor(
        for value: DragGesture.Value,
        barWidth: CGFloat,
        count: Int,
        selectedIndex: Int
    ) -> CGFloat? {
        guard abs(value.translation.width) > dragThreshold else { return nil }
        let startSlot = CampusTabDragMath.slotIndex(
            forX: value.startLocation.x,
            barWidth: barWidth,
            horizontalInset: horizontalInset,
            count: count
        )
        if startSlot == selectedIndex { return CGFloat(selectedIndex) }
        return CampusTabDragMath.continuousProgress(
            forX: value.startLocation.x,
            barWidth: barWidth,
            horizontalInset: horizontalInset,
            count: count
        )
    }
}
