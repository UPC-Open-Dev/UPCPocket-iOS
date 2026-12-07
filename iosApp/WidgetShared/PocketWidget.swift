import WidgetKit

enum PocketWidget: CaseIterable, Identifiable {
    case today, todayTomorrow, week, cardBalance, power, todo

    var id: Self { self }

    var title: String {
        switch self {
        case .today: "今日课表"
        case .todayTomorrow: "今明课表"
        case .week: "本周课表"
        case .cardBalance: "校园卡余额"
        case .power: "唐岛湾电量"
        case .todo: "待办清单"
        }
    }

    var families: [WidgetFamily] {
        switch self {
        case .today, .cardBalance, .power: [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline]
        case .todayTomorrow: [.systemMedium, .systemLarge]
        case .week: [.systemLarge, .systemExtraLarge]
        case .todo: [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
        }
    }

    var sizeLabel: String {
        let desktop = families.compactMap { family -> String? in
            switch family {
            case .systemSmall: "小"
            case .systemMedium: "中"
            case .systemLarge: "大"
            case .systemExtraLarge: "超大（iPad）"
            default: nil
            }
        }
        let lockScreen = families.compactMap { family -> String? in
            switch family {
            case .accessoryRectangular: "矩形"
            case .accessoryInline: "行内"
            default: nil
            }
        }
        let homeLabel = "桌面 " + desktop.joined(separator: "、")
        return lockScreen.isEmpty ? homeLabel : homeLabel + " · 锁屏 " + lockScreen.joined(separator: "、")
    }
}
