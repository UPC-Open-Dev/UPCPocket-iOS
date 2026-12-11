import Foundation
import Observation
import SwiftUI

enum HomeModuleID: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case today
    case campusOverview
    case favorites
    case teachingWeek

    var id: Self { self }

    var label: String {
        switch self {
        case .today: "今日日程"
        case .campusOverview: "校园账户"
        case .favorites: "常用服务"
        case .teachingWeek: "教学周"
        }
    }

    var subtitle: String {
        switch self {
        case .today: "展示选定日期的课程与本机日程安排"
        case .campusOverview: "显示校园卡余额、宿舍电量与待办摘要"
        case .favorites: "显示已在服务目录置顶的常用入口"
        case .teachingWeek: "显示当前教学周进度条与学期来源"
        }
    }

    var icon: String {
        switch self {
        case .today: "calendar.day.timeline.left"
        case .campusOverview: "creditcard"
        case .favorites: "pin"
        case .teachingWeek: "chart.bar"
        }
    }

    static let defaultOrder: [HomeModuleID] = [.today, .campusOverview, .favorites, .teachingWeek]

    static func normalizeOrder(_ candidate: [HomeModuleID]) -> [HomeModuleID] {
        var seen = Set<HomeModuleID>()
        var result: [HomeModuleID] = []
        for item in candidate where seen.insert(item).inserted {
            result.append(item)
        }
        for fallback in defaultOrder where seen.insert(fallback).inserted {
            result.append(fallback)
        }
        return result
    }

    static func parseStoredOrder(_ raw: String?) -> [HomeModuleID] {
        guard let raw, !raw.isEmpty else { return defaultOrder }
        let tokens = raw.split(separator: ",").compactMap {
            HomeModuleID(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return normalizeOrder(tokens)
    }

    static func encodeOrder(_ order: [HomeModuleID]) -> String {
        normalizeOrder(order).map(\.rawValue).joined(separator: ",")
    }

    static func parseHiddenModules(_ raw: [String]?) -> Set<HomeModuleID> {
        guard let raw else { return [] }
        return Set(raw.compactMap {
            HomeModuleID(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines))
        })
    }
}

enum HomeMottoMode: String, CaseIterable, Identifiable, Sendable {
    case randomPoem
    case custom

    var id: Self { self }

    var label: String {
        switch self {
        case .randomPoem: "随机诗句"
        case .custom: "自定义"
        }
    }

    var subtitle: String? {
        switch self {
        case .randomPoem: "随节日和时段变化"
        case .custom: nil
        }
    }
}

enum HomeMottoHelper {
    static let maxLength = 60

    static func sanitizeDraft(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: " ")
        return String(singleLine.prefix(maxLength))
    }

    static func normalize(_ raw: String) -> String {
        sanitizeDraft(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolve(
        enabled: Bool,
        mode: HomeMottoMode,
        customMotto: String,
        randomPoem: String
    ) -> String? {
        guard enabled else { return nil }
        switch mode {
        case .randomPoem:
            let trimmed = randomPoem.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .custom:
            let normalized = normalize(customMotto)
            return normalized.isEmpty ? nil : normalized
        }
    }
}

enum HomeAnniversaryMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case countDown
    case countUp

    var id: Self { self }

    var label: String {
        switch self {
        case .countDown: "倒计时"
        case .countUp: "正计时"
        }
    }
}

enum HomeAnniversaryTextSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case small, standard, large

    var id: Self { self }
    var label: String {
        switch self {
        case .small: "较小"
        case .standard: "标准"
        case .large: "较大"
        }
    }

    var font: Font {
        switch self {
        case .small: .caption2
        case .standard: .caption
        case .large: .subheadline
        }
    }
}

struct HomeAnniversarySettings: Equatable, Codable, Sendable {
    var title: String = ""
    var day: String? = nil
    var mode: HomeAnniversaryMode = .countDown
    var visible: Bool = false
    private var savedTextSize: HomeAnniversaryTextSize?

    var textSize: HomeAnniversaryTextSize {
        get { savedTextSize ?? .standard }
        set { savedTextSize = newValue == .standard ? nil : newValue }
    }

    init(
        title: String = "", day: String? = nil, mode: HomeAnniversaryMode = .countDown,
        visible: Bool = false, textSize: HomeAnniversaryTextSize = .standard
    ) {
        self.title = title
        self.day = day
        self.mode = mode
        self.visible = visible
        self.textSize = textSize
    }
}

struct HomeAnniversaryLine: Equatable, Sendable {
    let title: String
    let countText: String
}

enum HomeAnniversaryCalculator {
    static func line(settings: HomeAnniversarySettings, todayDay: String) -> HomeAnniversaryLine? {
        guard settings.visible else { return nil }
        let title = settings.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty,
              let targetRaw = settings.day,
              let targetDate = CampusClock.date(targetRaw),
              let todayDate = CampusClock.date(todayDay) else {
            return nil
        }

        let todayStart = CampusClock.calendar.startOfDay(for: todayDate)
        let targetStart = CampusClock.calendar.startOfDay(for: targetDate)
        let days = CampusClock.calendar.dateComponents([.day], from: todayStart, to: targetStart).day ?? 0

        let countText: String
        switch settings.mode {
        case .countUp:
            if days > 0 {
                countText = "还有 \(days) 天开始"
            } else if days == 0 {
                countText = "第 1 天"
            } else {
                countText = "第 \(-days + 1) 天"
            }
        case .countDown:
            if days > 0 {
                countText = "还有 \(days) 天"
            } else if days == 0 {
                countText = "就是今天"
            } else {
                countText = "已过 \(-days) 天"
            }
        }
        return HomeAnniversaryLine(title: title, countText: countText)
    }
}

@MainActor
@Observable
final class HomePreferencesModel {
    private static let heroBannerKey = "home.heroBannerEnabled"
    private static let mottoEnabledKey = "home.mottoEnabled"
    private static let mottoModeKey = "home.mottoMode"
    private static let customMottoKey = "home.customMotto"
    private static let anniversaryKey = "home.anniversary.json"
    private static let moduleOrderKey = "home.moduleOrder"
    private static let hiddenModulesKey = "home.hiddenModules"
    private static let moduleReorderEnabledKey = "home.moduleReorderEnabled"

    private let defaults: UserDefaults

    var heroBannerEnabled: Bool {
        didSet { defaults.set(heroBannerEnabled, forKey: Self.heroBannerKey) }
    }

    var mottoEnabled: Bool {
        didSet { defaults.set(mottoEnabled, forKey: Self.mottoEnabledKey) }
    }

    var mottoMode: HomeMottoMode {
        didSet { defaults.set(mottoMode.rawValue, forKey: Self.mottoModeKey) }
    }

    var customMotto: String {
        didSet {
            let normalized = HomeMottoHelper.normalize(customMotto)
            if customMotto != normalized {
                customMotto = normalized
                return
            }
            defaults.set(normalized, forKey: Self.customMottoKey)
        }
    }

    var anniversary: HomeAnniversarySettings {
        didSet {
            var cleaned = anniversary
            cleaned.title = cleaned.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let day = cleaned.day, CampusClock.date(day) == nil {
                cleaned.day = nil
            }
            if cleaned != anniversary {
                anniversary = cleaned
                return
            }
            if let encoded = try? JSONEncoder().encode(cleaned) {
                defaults.set(encoded, forKey: Self.anniversaryKey)
            }
        }
    }

    var moduleOrder: [HomeModuleID] {
        didSet {
            let normalized = HomeModuleID.normalizeOrder(moduleOrder)
            if normalized != moduleOrder {
                moduleOrder = normalized
                return
            }
            defaults.set(HomeModuleID.encodeOrder(normalized), forKey: Self.moduleOrderKey)
        }
    }

    var hiddenModules: Set<HomeModuleID> {
        didSet {
            defaults.set(hiddenModules.map(\.rawValue).sorted(), forKey: Self.hiddenModulesKey)
        }
    }

    var moduleReorderEnabled: Bool {
        didSet { defaults.set(moduleReorderEnabled, forKey: Self.moduleReorderEnabledKey) }
    }

    var visibleModules: [HomeModuleID] {
        moduleOrder.filter { !hiddenModules.contains($0) }
    }

    var summaryText: String {
        let visibleCount = visibleModules.count
        return "显示 \(visibleCount)/\(HomeModuleID.allCases.count) 个模块"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        heroBannerEnabled = defaults.object(forKey: Self.heroBannerKey) as? Bool ?? true
        mottoEnabled = defaults.object(forKey: Self.mottoEnabledKey) as? Bool ?? true
        mottoMode = HomeMottoMode(rawValue: defaults.string(forKey: Self.mottoModeKey) ?? "") ?? .randomPoem
        customMotto = HomeMottoHelper.normalize(defaults.string(forKey: Self.customMottoKey) ?? "")
        if let data = defaults.data(forKey: Self.anniversaryKey),
           let decoded = try? JSONDecoder().decode(HomeAnniversarySettings.self, from: data) {
            anniversary = decoded
        } else {
            anniversary = HomeAnniversarySettings()
        }
        moduleOrder = HomeModuleID.parseStoredOrder(defaults.string(forKey: Self.moduleOrderKey))
        hiddenModules = HomeModuleID.parseHiddenModules(defaults.stringArray(forKey: Self.hiddenModulesKey))
        moduleReorderEnabled = defaults.object(forKey: Self.moduleReorderEnabledKey) as? Bool ?? true
    }

    func isModuleVisible(_ module: HomeModuleID) -> Bool {
        !hiddenModules.contains(module)
    }

    func setModuleVisible(_ module: HomeModuleID, visible: Bool) {
        if visible {
            hiddenModules.remove(module)
        } else {
            hiddenModules.insert(module)
        }
    }

    func moveModule(_ module: HomeModuleID, offset: Int) {
        guard let index = moduleOrder.firstIndex(of: module) else { return }
        let target = index + offset
        guard moduleOrder.indices.contains(target) else { return }
        var copy = moduleOrder
        copy.swapAt(index, target)
        moduleOrder = copy
    }

    func moveVisibleModule(_ module: HomeModuleID, offset: Int) {
        let visible = visibleModules
        guard let visibleIndex = visible.firstIndex(of: module) else { return }
        let targetVisibleIndex = visibleIndex + offset
        guard visible.indices.contains(targetVisibleIndex),
              let first = moduleOrder.firstIndex(of: module),
              let second = moduleOrder.firstIndex(of: visible[targetVisibleIndex]) else { return }
        var copy = moduleOrder
        copy.swapAt(first, second)
        moduleOrder = copy
    }

    func reorderModule(dragged: HomeModuleID, before target: HomeModuleID) {
        guard dragged != target,
              let fromIndex = moduleOrder.firstIndex(of: dragged),
              moduleOrder.contains(target) else { return }
        var copy = moduleOrder
        let item = copy.remove(at: fromIndex)
        if let toIndex = copy.firstIndex(of: target) {
            let insertIndex = fromIndex <= toIndex ? min(copy.count, toIndex + 1) : toIndex
            copy.insert(item, at: insertIndex)
        } else {
            copy.append(item)
        }
        moduleOrder = copy
    }

    func resetModuleLayout() {
        moduleOrder = HomeModuleID.defaultOrder
        hiddenModules = []
    }

    func resolvedMotto(forDay day: String, period: HomeDayPeriod, seed: Int = 0) -> String? {
        let randomPoem = HomeHeroPoems.selectPoem(forDay: day, period: period, seed: seed)
        return HomeMottoHelper.resolve(
            enabled: mottoEnabled,
            mode: mottoMode,
            customMotto: customMotto,
            randomPoem: randomPoem
        )
    }

    func anniversaryLine(forDay day: String) -> HomeAnniversaryLine? {
        HomeAnniversaryCalculator.line(settings: anniversary, todayDay: day)
    }
}

private struct HomePreferencesKey: EnvironmentKey {
    @MainActor static let defaultValue = HomePreferencesModel()
}

extension EnvironmentValues {
    var homePreferences: HomePreferencesModel {
        get { self[HomePreferencesKey.self] }
        set { self[HomePreferencesKey.self] = newValue }
    }
}
