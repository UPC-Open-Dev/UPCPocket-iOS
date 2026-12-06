import SwiftUI
import UIKit
import Observation

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppearanceSurface: String, CaseIterable, Identifiable {
    case glass, solid
    var id: Self { self }
    var title: String { self == .glass ? "液态玻璃" : "质感" }
    var subtitle: String {
        self == .glass
            ? "通透折射玻璃卡片、玻璃按键与可拖动液态底栏"
            : "实色高对比卡片、清晰边界与沉稳质感按键"
    }
    func usesTransparency(reduceTransparency: Bool) -> Bool { self == .glass && !reduceTransparency }
}

enum AppearanceAccentHelper {
    static let defaultCustomHex = "#1A73E8"

    static let curatedHexes: [String] = [
        "#1A73E8",
        "#3949AB",
        "#00838F",
        "#2E7D32",
        "#558B2F",
        "#E8710A",
        "#D84315",
        "#C62828",
        "#D81B60",
        "#8E24AA",
        "#6750A4",
        "#546E7A",
    ]

    static func normalizeHex(_ raw: String) -> String? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, UInt32(cleaned, radix: 16) != nil else { return nil }
        return "#\(cleaned.uppercased())"
    }

    static func rgbComponents(hex: String) -> (r: Double, g: Double, b: Double)? {
        guard let normalized = normalizeHex(hex) else { return nil }
        let digits = String(normalized.dropFirst())
        guard let value = UInt32(digits, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    static func formatHex(r: Double, g: Double, b: Double) -> String {
        let ri = min(255, max(0, Int((r * 255.0).rounded())))
        let gi = min(255, max(0, Int((g * 255.0).rounded())))
        let bi = min(255, max(0, Int((b * 255.0).rounded())))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    static func hexString(from color: Color) -> String? {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return formatHex(r: Double(r), g: Double(g), b: Double(b))
    }

    static func adaptiveAccentColor(hex: String) -> Color {
        let rgb = rgbComponents(hex: hex) ?? rgbComponents(hex: defaultCustomHex)!
        let luminance = 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b

        let lightFactor = luminance > 0.55 ? 0.68 : 0.90
        let light = UIColor(
            red: CGFloat(rgb.r * lightFactor),
            green: CGFloat(rgb.g * lightFactor),
            blue: CGFloat(rgb.b * lightFactor),
            alpha: 1
        )
        let darkMix = luminance < 0.35 ? 0.42 : 0.22
        let dark = UIColor(
            red: CGFloat(rgb.r + (1.0 - rgb.r) * darkMix),
            green: CGFloat(rgb.g + (1.0 - rgb.g) * darkMix),
            blue: CGFloat(rgb.b + (1.0 - rgb.b) * darkMix),
            alpha: 1
        )
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    static func selectionFillColor(hex: String) -> Color {
        let rgb = rgbComponents(hex: hex) ?? rgbComponents(hex: defaultCustomHex)!
        let luminance = 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
        // Keep white foreground text legible over the selected pill.
        let scale = luminance > 0.36 ? min(0.75, 0.34 / max(0.01, luminance)) : 1.0
        return Color(
            red: rgb.r * scale,
            green: rgb.g * scale,
            blue: rgb.b * scale
        )
    }

    static func rawColor(hex: String) -> Color {
        let rgb = rgbComponents(hex: hex) ?? rgbComponents(hex: defaultCustomHex)!
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

enum AppearanceAccent: String, CaseIterable, Identifiable {
    case blue, teal, purple, rose, green, amber, graphite, custom
    var id: Self { self }

    var title: String {
        switch self {
        case .blue: "海蓝"
        case .teal: "青绿"
        case .purple: "紫色"
        case .rose: "玫红"
        case .green: "森绿"
        case .amber: "琥珀"
        case .graphite: "石墨"
        case .custom: "取色卡"
        }
    }

    var color: Color {
        switch self {
        case .blue: PocketStyle.accent
        case .teal: adaptiveColor(dark: UIColor(red: 0.44, green: 0.83, blue: 0.76, alpha: 1))
        case .purple: adaptiveColor(dark: UIColor(red: 0.78, green: 0.70, blue: 1, alpha: 1))
        case .rose: adaptiveColor(dark: UIColor(red: 1, green: 0.69, blue: 0.76, alpha: 1))
        case .green: adaptiveColor(dark: UIColor(red: 0.56, green: 0.86, blue: 0.58, alpha: 1))
        case .amber: adaptiveColor(dark: UIColor(red: 0.99, green: 0.76, blue: 0.38, alpha: 1))
        case .graphite: adaptiveColor(dark: UIColor(red: 0.76, green: 0.80, blue: 0.85, alpha: 1))
        case .custom: AppearanceAccentHelper.adaptiveAccentColor(hex: AppearanceAccentHelper.defaultCustomHex)
        }
    }

    // White text on the selected navigation item remains legible in both schemes.
    var selection: Color { Color(uiColor: selectionColor) }

    private var selectionColor: UIColor {
        switch self {
        case .blue: UIColor(red: 0.10, green: 0.36, blue: 0.58, alpha: 1)
        case .teal: UIColor(red: 0, green: 0.38, blue: 0.35, alpha: 1)
        case .purple: UIColor(red: 0.37, green: 0.25, blue: 0.65, alpha: 1)
        case .rose: UIColor(red: 0.61, green: 0.18, blue: 0.33, alpha: 1)
        case .green: UIColor(red: 0.16, green: 0.44, blue: 0.22, alpha: 1)
        case .amber: UIColor(red: 0.63, green: 0.34, blue: 0.04, alpha: 1)
        case .graphite: UIColor(red: 0.29, green: 0.33, blue: 0.38, alpha: 1)
        case .custom: UIColor(red: 0.10, green: 0.45, blue: 0.91, alpha: 1)
        }
    }

    private func adaptiveColor(dark: UIColor) -> Color {
        let light = selectionColor
        return Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
    }
}

enum AppearancePalette: String, CaseIterable, Identifiable {
    case classic, ocean, warm
    var id: Self { self }

    var title: String {
        switch self {
        case .classic: "经典"
        case .ocean: "海洋"
        case .warm: "暖色"
        }
    }

    var colors: [Color] {
        switch self {
        case .classic: [.blue, .teal, .orange, .indigo, .pink, .green, .purple, .cyan]
        case .ocean: [.blue, .teal, .indigo, .cyan, .mint, .purple, .green, .blue]
        case .warm: [.orange, .pink, .red, .purple, .brown, .yellow, .indigo, .teal]
        }
    }
}

@Observable
final class AppearanceModel {
    static let defaultCustomBackgroundOpacity = 0.55
    static let minCustomBackgroundOpacity = 0.15
    static let maxCustomBackgroundOpacity = 0.90

    private static let customAccentHexKey = "appearance.customAccentHex"
    private static let globalOpacityKey = "appearance.customBackgroundOpacity"
    private static let cardOpacityKey = "appearance.customCardBackgroundOpacity"

    private let defaults: UserDefaults
    @ObservationIgnored private let backgroundStore: CustomBackgroundStore?

    var mode: AppearanceMode { didSet { defaults.set(mode.rawValue, forKey: "appearance.mode") } }
    var surface: AppearanceSurface { didSet { defaults.set(surface.rawValue, forKey: "appearance.surface") } }
    var accent: AppearanceAccent { didSet { defaults.set(accent.rawValue, forKey: "appearance.accent") } }
    var palette: AppearancePalette { didSet { defaults.set(palette.rawValue, forKey: "appearance.palette") } }

    var customAccentHex: String {
        didSet {
            let normalized = AppearanceAccentHelper.normalizeHex(customAccentHex)
                ?? AppearanceAccentHelper.defaultCustomHex
            if customAccentHex != normalized {
                customAccentHex = normalized
                return
            }
            defaults.set(normalized, forKey: Self.customAccentHexKey)
        }
    }

    var customBackgroundOpacity: Double {
        didSet {
            let sanitized = Self.sanitizeOpacity(customBackgroundOpacity)
            if abs(customBackgroundOpacity - sanitized) > 0.0001 {
                customBackgroundOpacity = sanitized
                return
            }
            defaults.set(sanitized, forKey: Self.globalOpacityKey)
        }
    }

    var customCardBackgroundOpacity: Double {
        didSet {
            let sanitized = Self.sanitizeOpacity(customCardBackgroundOpacity)
            if abs(customCardBackgroundOpacity - sanitized) > 0.0001 {
                customCardBackgroundOpacity = sanitized
                return
            }
            defaults.set(sanitized, forKey: Self.cardOpacityKey)
        }
    }

    private(set) var customBackgroundImage: UIImage?
    private(set) var extractedBackgroundHexes: [String] = []
    private(set) var isImportingBackground = false
    private(set) var backgroundError: String?

    private(set) var customCardBackgroundImage: UIImage?
    private(set) var isImportingCardBackground = false
    private(set) var cardBackgroundError: String?

    var hasCustomBackground: Bool { customBackgroundImage != nil }
    var hasCustomCardBackground: Bool { customCardBackgroundImage != nil }

    var resolvedAccentColor: Color {
        if accent == .custom {
            return AppearanceAccentHelper.adaptiveAccentColor(hex: customAccentHex)
        }
        return accent.color
    }

    var resolvedSelectionColor: Color {
        if accent == .custom {
            return AppearanceAccentHelper.selectionFillColor(hex: customAccentHex)
        }
        return accent.selection
    }

    var summaryText: String {
        "\(mode.title) · \(surface.title) · \(accent.title)"
    }

    static func sanitizeOpacity(_ raw: Double?) -> Double {
        guard let raw, raw.isFinite else { return defaultCustomBackgroundOpacity }
        return min(maxCustomBackgroundOpacity, max(minCustomBackgroundOpacity, raw))
    }

    init(
        defaults: UserDefaults = .standard,
        backgroundStore: CustomBackgroundStore? = nil
    ) {
        self.defaults = defaults
        self.backgroundStore = backgroundStore ?? (defaults === UserDefaults.standard ? CustomBackgroundStore() : nil)
        mode = AppearanceMode(rawValue: defaults.string(forKey: "appearance.mode") ?? "") ?? .system
        surface = AppearanceSurface(rawValue: defaults.string(forKey: "appearance.surface") ?? "") ?? .glass
        accent = AppearanceAccent(rawValue: defaults.string(forKey: "appearance.accent") ?? "") ?? .blue
        palette = AppearancePalette(rawValue: defaults.string(forKey: "appearance.palette") ?? "") ?? .classic
        customAccentHex = AppearanceAccentHelper.normalizeHex(
            defaults.string(forKey: Self.customAccentHexKey) ?? ""
        ) ?? AppearanceAccentHelper.defaultCustomHex

        let storedGlobalOpacity = defaults.object(forKey: Self.globalOpacityKey) as? Double
        customBackgroundOpacity = Self.sanitizeOpacity(storedGlobalOpacity)
        let storedCardOpacity = defaults.object(forKey: Self.cardOpacityKey) as? Double
        customCardBackgroundOpacity = Self.sanitizeOpacity(storedCardOpacity)
    }

    @MainActor
    func restoreCustomBackgrounds() async {
        guard let store = backgroundStore else { return }
        async let globalImage = store.load(for: .global)
        async let globalSeeds = store.extractSeedsFromSaved(for: .global, maxColors: 4)
        async let cardImage = store.load(for: .campusCard)

        let resolvedGlobal = await globalImage
        let resolvedSeeds = await globalSeeds
        let resolvedCard = await cardImage

        customBackgroundImage = resolvedGlobal
        extractedBackgroundHexes = resolvedGlobal != nil ? resolvedSeeds : []
        customCardBackgroundImage = resolvedCard
    }

    @MainActor
    func importBackground(data: Data, slot: CustomBackgroundSlot) async {
        guard let store = backgroundStore else { return }
        switch slot {
        case .global:
            guard !isImportingBackground else { return }
            isImportingBackground = true
            backgroundError = nil
        case .campusCard:
            guard !isImportingCardBackground else { return }
            isImportingCardBackground = true
            cardBackgroundError = nil
        }

        let result = await store.save(data: data, for: slot)
        switch slot {
        case .global:
            isImportingBackground = false
            switch result {
            case .success(let output):
                customBackgroundImage = output.image
                extractedBackgroundHexes = output.extractedHexes
                backgroundError = nil
            case .failure(.unreadableImage):
                backgroundError = "无法读取所选图片，请换一张重试"
            case .failure(.saveFailed):
                backgroundError = "保存背景图片失败，请重试"
            }
        case .campusCard:
            isImportingCardBackground = false
            switch result {
            case .success(let output):
                customCardBackgroundImage = output.image
                cardBackgroundError = nil
            case .failure(.unreadableImage):
                cardBackgroundError = "无法读取所选图片，请换一张重试"
            case .failure(.saveFailed):
                cardBackgroundError = "保存校园卡背景失败，请重试"
            }
        }
    }

    @MainActor
    func clearBackground(slot: CustomBackgroundSlot) async {
        guard let store = backgroundStore else { return }
        switch slot {
        case .global:
            guard !isImportingBackground else { return }
            isImportingBackground = true
            backgroundError = nil
            let cleared = await store.clear(for: .global)
            isImportingBackground = false
            if cleared {
                customBackgroundImage = nil
                extractedBackgroundHexes = []
                backgroundError = nil
            } else {
                backgroundError = "清除背景失败，请重试"
            }
        case .campusCard:
            guard !isImportingCardBackground else { return }
            isImportingCardBackground = true
            cardBackgroundError = nil
            let cleared = await store.clear(for: .campusCard)
            isImportingCardBackground = false
            if cleared {
                customCardBackgroundImage = nil
                cardBackgroundError = nil
            } else {
                cardBackgroundError = "清除校园卡背景失败，请重试"
            }
        }
    }
}

private struct AppearanceKey: EnvironmentKey {
    static let defaultValue = AppearanceModel()
}

extension EnvironmentValues {
    var appearance: AppearanceModel {
        get { self[AppearanceKey.self] }
        set { self[AppearanceKey.self] = newValue }
    }
}
