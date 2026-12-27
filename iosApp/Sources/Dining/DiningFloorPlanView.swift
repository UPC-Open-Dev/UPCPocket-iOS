import SwiftUI

func diningCategoryAccentColor(_ category: String) -> Color {
    switch category.uppercased() {
    case "SELF": Color(red: 0x0E / 255, green: 0x74 / 255, blue: 0x90 / 255)
    case "RICE": Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
    case "NOODLE": Color(red: 0xEA / 255, green: 0x58 / 255, blue: 0x0C / 255)
    case "DRINK": Color(red: 0x25 / 255, green: 0x63 / 255, blue: 0xEB / 255)
    case "HALAL": Color(red: 0x05 / 255, green: 0x96 / 255, blue: 0x69 / 255)
    case "CLOSED": Color(red: 0x64 / 255, green: 0x74 / 255, blue: 0x8B / 255)
    case "EMPTY": Color(red: 0x94 / 255, green: 0xA3 / 255, blue: 0xB8 / 255)
    default: Color(red: 0x47 / 255, green: 0x55 / 255, blue: 0x69 / 255)
    }
}

/// Vertical topography floor-plan view faithfully adapted from Android Zhushan 2F/3F blueprint.
struct DiningFloorPlanView: View {
    let floor: DiningFloor
    let stalls: [DiningStall]
    let favorites: Set<String>
    let onStallClick: (DiningStall) -> Void
    let onToggleFavorite: (String) -> Void

    var body: some View {
        let topStalls = stalls.filter(\.isTop).sorted { $0.sortOrder < $1.sortOrder }
        let hallStalls = stalls.filter { !$0.isTop }

        VStack(alignment: .leading, spacing: 12) {
            if !topStalls.isEmpty {
                if floor.topType == "self", let hero = topStalls.first {
                    SelfServiceHeroCard(
                        stall: hero,
                        isFavorite: favorites.contains(hero.id),
                        onClick: { onStallClick(hero) },
                        onToggleFavorite: { onToggleFavorite(hero.id) }
                    )
                } else {
                    HStack(spacing: 6) {
                        ForEach(topStalls) { stall in
                            TopRowMiniCard(
                                stall: stall,
                                isFavorite: favorites.contains(stall.id),
                                onClick: { onStallClick(stall) }
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            ForEach(floor.layout.sections) { section in
                let sectionStalls = hallStalls.filter { $0.sectionId == section.id }
                if !sectionStalls.isEmpty {
                    if section.halal {
                        HalalPartitionDivider(label: section.label, en: section.en)
                    } else if !section.label.isEmpty {
                        HStack {
                            Text(section.label)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if !section.en.isEmpty {
                                Text(section.en)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 4)
                    }

                    ForEach(section.groups, id: \.index) { group in
                        let groupStalls = sectionStalls
                            .filter { $0.groupIndex == group.index }
                            .sorted { $0.sortOrder < $1.sortOrder }
                        if !groupStalls.isEmpty {
                            if let divider = group.divider, !divider.isEmpty {
                                CorridorDividerBadge(label: divider)
                            }
                            HStack(alignment: .top, spacing: 8) {
                                ArchitecturalHallStrip(
                                    halal: section.halal,
                                    showAmenities: group.index == 0
                                )
                                .frame(width: 68)
                                .frame(maxHeight: .infinity)

                                VStack(spacing: 8) {
                                    ForEach(groupStalls) { stall in
                                        FloorStallCard(
                                            stall: stall,
                                            isFavorite: favorites.contains(stall.id),
                                            onClick: { onStallClick(stall) },
                                            onToggleFavorite: { onToggleFavorite(stall.id) }
                                        )
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

private struct SelfServiceHeroCard: View {
    let stall: DiningStall
    let isFavorite: Bool
    let onClick: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        let accent = diningCategoryAccentColor(stall.category)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4)
                .fill(accent)
                .frame(width: 5, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stall.code)
                        .font(.caption2.bold())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    Text(stall.shortName)
                        .font(.headline)
                        .lineLimit(1)
                }
                Text(stall.subtitle.isEmpty ? stall.summary : stall.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    if stall.refPrice > 0 {
                        Text("约 ¥\(stall.refPrice)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                    Text(formatDiningRatingBadge(stall))
                        .font(.caption2)
                        .foregroundStyle(stall.reviewCount > 0 ? Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255) : .secondary)
                }
            }
            Spacer(minLength: 0)
            DiningFavoriteStarButton(isFavorite: isFavorite, action: onToggleFavorite)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: shape)
        .overlay(shape.strokeBorder(accent.opacity(0.35), lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: onClick)
    }
}

private struct TopRowMiniCard: View {
    let stall: DiningStall
    let isFavorite: Bool
    let onClick: () -> Void

    var body: some View {
        let accent = diningCategoryAccentColor(stall.category)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(stall.code)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(gold)
                }
            }
            Text(stall.shortName)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Text(footerText)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: 92, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: shape)
        .overlay(shape.strokeBorder(isFavorite ? gold : Color(.separator), lineWidth: 0.75))
        .contentShape(shape)
        .onTapGesture(perform: onClick)
    }

    private var footerText: String {
        if stall.reviewCount > 0, let avg = stall.avgScore {
            return String(format: "★%.1f", locale: Locale(identifier: "en_US_POSIX"), avg)
        }
        if stall.refPrice > 0 { return "¥\(stall.refPrice)" }
        return diningCategoryLabel(stall.category)
    }
}

private struct HalalPartitionDivider: View {
    let label: String
    let en: String

    var body: some View {
        let green = Color(red: 0x05 / 255, green: 0x96 / 255, blue: 0x69 / 255)
        HStack(spacing: 8) {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(green.opacity(0.14)))
                var hatch = Path()
                var x = -size.height
                while x < size.width + size.height {
                    hatch.move(to: CGPoint(x: x, y: size.height))
                    hatch.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 8
                }
                context.stroke(hatch, with: .color(green.opacity(0.55)), lineWidth: 1.2)
                var borders = Path()
                borders.move(to: CGPoint(x: 0, y: 0.75))
                borders.addLine(to: CGPoint(x: size.width, y: 0.75))
                borders.move(to: CGPoint(x: 0, y: size.height - 0.75))
                borders.addLine(to: CGPoint(x: size.width, y: size.height - 0.75))
                context.stroke(borders, with: .color(green), lineWidth: 1.5)
            }
            .frame(height: 10)
            .frame(maxWidth: .infinity)

            Text(en.isEmpty ? label : "\(label) · \(en)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(green)
                .lineLimit(1)
        }
        .padding(.top, 6)
    }
}

private struct CorridorDividerBadge: View {
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color(.separator)).frame(height: 0.5)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: Capsule())
            Rectangle().fill(Color(.separator)).frame(height: 0.5)
        }
        .padding(.vertical, 2)
    }
}

private struct ArchitecturalHallStrip: View {
    let halal: Bool
    let showAmenities: Bool

    var body: some View {
        let halalGreen = Color(red: 0x05 / 255, green: 0x96 / 255, blue: 0x69 / 255)
        let wallColor = halal ? halalGreen : Color.secondary.opacity(0.45)
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(halal ? halalGreen.opacity(0.06) : Color(.tertiarySystemGroupedBackground))
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let tableColor = Color.secondary.opacity(0.22)
                let chairColor = Color.secondary.opacity(0.48)
                var ty: CGFloat = showAmenities ? 42 : 14
                while ty + 14 < h - 10 {
                    let rect = CGRect(x: 10, y: ty, width: 24, height: 14)
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(tableColor))
                    for pt in [
                        CGPoint(x: 15, y: ty - 3),
                        CGPoint(x: 29, y: ty - 3),
                        CGPoint(x: 15, y: ty + 17),
                        CGPoint(x: 29, y: ty + 17),
                    ] {
                        context.fill(
                            Path(ellipseIn: CGRect(x: pt.x - 2, y: pt.y - 2, width: 4, height: 4)),
                            with: .color(chairColor)
                        )
                    }
                    ty += 46
                }

                if halal {
                    context.fill(
                        Path(CGRect(x: w - 8, y: 0, width: 8, height: h)),
                        with: .color(halalGreen.opacity(0.16))
                    )
                    var hatch = Path()
                    var y: CGFloat = 0
                    while y < h {
                        hatch.move(to: CGPoint(x: w - 7, y: y + 5))
                        hatch.addLine(to: CGPoint(x: w - 1, y: y))
                        y += 10
                    }
                    context.stroke(hatch, with: .color(halalGreen.opacity(0.55)), lineWidth: 1)
                    var edge = Path()
                    edge.move(to: CGPoint(x: w - 8, y: 0))
                    edge.addLine(to: CGPoint(x: w - 8, y: h))
                    context.stroke(edge, with: .color(halalGreen), lineWidth: 1.2)
                    let arcY = max(24, h * 0.5)
                    var doorArc = Path()
                    doorArc.addArc(
                        center: CGPoint(x: w - 18, y: arcY - 10),
                        radius: 10,
                        startAngle: .degrees(90),
                        endAngle: .degrees(180),
                        clockwise: false
                    )
                    context.stroke(doorArc, with: .color(halalGreen.opacity(0.7)), lineWidth: 1)
                    context.fill(Path(CGRect(x: w - 9, y: 0, width: 8, height: 8)), with: .color(halalGreen))
                } else {
                    var edge = Path()
                    edge.move(to: CGPoint(x: w - 2, y: 6))
                    edge.addLine(to: CGPoint(x: w - 2, y: max(6, h - 6)))
                    context.stroke(edge, with: .color(wallColor), lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if showAmenities {
                Text(halal ? "清真\n门厅" : "客梯\n大厅")
                    .font(.system(size: 9))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(halal ? halalGreen : .secondary)
                    .padding(.top, 8)
                    .padding(.trailing, 6)
            }
        }
    }
}

private struct FloorStallCard: View {
    let stall: DiningStall
    let isFavorite: Bool
    let onClick: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        let isInactive = stall.status == "CLOSED" || stall.status == "EMPTY"
        let accent = diningCategoryAccentColor(stall.category)
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        let minHeight: CGFloat = switch stall.spanHint {
        case "tall": 96
        case "mid": 78
        default: 62
        }
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(isInactive ? accent.opacity(0.45) : accent)
                .frame(width: 4)
                .padding(.vertical, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(stall.code)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    Text(stall.shortName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isInactive ? .secondary : .primary)
                        .lineLimit(1)
                    if isInactive {
                        Text(stall.status == "CLOSED" ? "暂闭" : "空窗")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                let desc = stall.subtitle.isEmpty ? stall.summary : stall.subtitle
                if !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(stall.spanHint == "tall" ? 2 : 1)
                }
                HStack(spacing: 8) {
                    if stall.refPrice > 0 {
                        Text("约 ¥\(stall.refPrice)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tint)
                    }
                    Text(formatDiningRatingBadge(stall))
                        .font(.system(size: 11))
                        .foregroundStyle(stall.reviewCount > 0 ? gold : .secondary)
                }
            }
            Spacer(minLength: 0)
            if !isInactive {
                DiningFavoriteStarButton(isFavorite: isFavorite, action: onToggleFavorite)
            } else {
                Spacer().frame(width: 28)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(
            isInactive ? Color(.tertiarySystemGroupedBackground) : Color(.secondarySystemGroupedBackground),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                isFavorite ? gold.opacity(0.7) : Color(.separator),
                lineWidth: isFavorite ? 1 : 0.75
            )
        )
        .contentShape(shape)
        .onTapGesture(perform: onClick)
    }
}

struct DiningFavoriteStarButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        let gold = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x06 / 255)
        Button(action: action) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 18))
                .foregroundStyle(isFavorite ? gold : Color.secondary.opacity(0.7))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏档口")
    }
}
