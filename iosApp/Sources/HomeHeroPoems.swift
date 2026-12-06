import Foundation

enum HomeDayPeriod: String, Equatable, Sendable {
    case morning
    case noon
    case afternoon
    case night

    var greeting: String {
        switch self {
        case .morning: "早上好"
        case .noon: "中午好"
        case .afternoon: "下午好"
        case .night: "晚上好"
        }
    }

    static func forHour(_ hour: Int) -> HomeDayPeriod {
        switch hour {
        case 5...10: .morning
        case 11...13: .noon
        case 14...17: .afternoon
        default: .night
        }
    }
}

enum HomeHeroFestival: Equatable, Sendable {
    case newYearDay
    case chuxi
    case springFestival
    case lanternFestival
    case qingming
    case laborDay
    case youthDay
    case dragonBoat
    case qixi
    case teachersDay
    case midAutumn
    case nationalDay
    case doubleNinth
    case winterSolstice
    case laba

    var poems: [String] {
        switch self {
        case .newYearDay:
            [
                "爆竹声中一岁除，春风送暖入屠苏。",
                "律回岁晚冰霜少，春到人间草木知。",
                "历添新岁月，春满旧山河。",
            ]
        case .chuxi:
            [
                "一夜连双岁，五更分二年。",
                "共欢新故岁，迎送一宵中。",
                "儿童强不睡，相守夜欢哗。",
            ]
        case .springFestival:
            [
                "千门万户曈曈日，总把新桃换旧符。",
                "愿得长如此，年年物候新。",
                "春风得意马蹄疾，一日看尽长安花。",
            ]
        case .lanternFestival:
            [
                "东风夜放花千树，更吹落、星如雨。",
                "火树银花合，星桥铁锁开。",
                "去年元夜时，花市灯如昼。",
            ]
        case .qingming:
            [
                "清明时节雨纷纷，路上行人欲断魂。",
                "梨花风起正清明，游子寻春半出城。",
                "况是清明好天气，不妨游衍莫忘归。",
            ]
        case .laborDay:
            [
                "昼出耘田夜绩麻，村庄儿女各当家。",
                "采得百花成蜜后，为谁辛苦为谁甜。",
                "纸上得来终觉浅，绝知此事要躬行。",
            ]
        case .youthDay:
            [
                "恰同学少年，风华正茂。",
                "长风破浪会有时，直挂云帆济沧海。",
                "大鹏一日同风起，扶摇直上九万里。",
            ]
        case .dragonBoat:
            [
                "粽包分两髻，艾束著危冠。",
                "节分端午自谁言，万古传闻为屈原。",
                "彩线轻缠红玉臂，小符斜挂绿云鬟。",
            ]
        case .qixi:
            [
                "两情若是久长时，又岂在朝朝暮暮。",
                "天阶夜色凉如水，卧看牵牛织女星。",
                "金风玉露一相逢，便胜却人间无数。",
            ]
        case .teachersDay:
            [
                "随风潜入夜，润物细无声。",
                "春蚕到死丝方尽，蜡炬成灰泪始干。",
                "落红不是无情物，化作春泥更护花。",
                "令公桃李满天下，何用堂前更种花。",
            ]
        case .midAutumn:
            [
                "但愿人长久，千里共婵娟。",
                "海上生明月，天涯共此时。",
                "今夜月明人尽望，不知秋思落谁家。",
                "明月几时有，把酒问青天。",
            ]
        case .nationalDay:
            [
                "江山如此多娇，引无数英雄竞折腰。",
                "喜看稻菽千重浪，遍地英雄下夕烟。",
                "红日初升，其道大光；河出伏流，一泻汪洋。",
            ]
        case .doubleNinth:
            [
                "遥知兄弟登高处，遍插茱萸少一人。",
                "待到重阳日，还来就菊花。",
                "人生易老天难老，岁岁重阳。",
            ]
        case .winterSolstice:
            [
                "天时人事日相催，冬至阳生春又来。",
                "岸容待腊将舒柳，山意冲寒欲放梅。",
                "绿蚁新醅酒，红泥小火炉。",
            ]
        case .laba:
            [
                "腊日常年暖尚遥，今年腊日冻全消。",
                "今朝佛粥更相馈，反觉江村节物新。",
            ]
        }
    }
}

struct HomeLunarDate: Equatable, Sendable {
    let year: Int
    let month: Int
    let day: Int
    let isLeap: Bool
}

enum HomeHeroPoems {
    static let generalPoems: [String] = [
        "海内存知己，天涯若比邻。",
        "山重水复疑无路，柳暗花明又一村。",
        "问渠那得清如许？为有源头活水来。",
        "读书不觉已春深，一寸光阴一寸金。",
        "黑发不知勤学早，白首方悔读书迟。",
        "博观而约取，厚积而薄发。",
        "宝剑锋从磨砺出，梅花香自苦寒来。",
        "长风破浪会有时，直挂云帆济沧海。",
        "会当凌绝顶，一览众山小。",
        "仰天大笑出门去，我辈岂是蓬蒿人。",
        "千磨万击还坚劲，任尔东西南北风。",
        "不畏浮云遮望眼，自缘身在最高层。",
        "莫愁前路无知己，天下谁人不识君。",
        "竹杖芒鞋轻胜马，谁怕？一蓑烟雨任平生。",
        "回首向来萧瑟处，归去，也无风雨也无晴。",
        "采菊东篱下，悠然见南山。",
        "行到水穷处，坐看云起时。",
        "疏影横斜水清浅，暗香浮动月黄昏。",
        "小荷才露尖尖角，早有蜻蜓立上头。",
        "接天莲叶无穷碧，映日荷花别样红。",
        "等闲识得东风面，万紫千红总是春。",
        "好雨知时节，当春乃发生。",
        "人间四月芳菲尽，山寺桃花始盛开。",
        "空山新雨后，天气晚来秋。",
        "明月松间照，清泉石上流。",
        "落霞与孤鹜齐飞，秋水共长天一色。",
        "晴空一鹤排云上，便引诗情到碧霄。",
        "停车坐爱枫林晚，霜叶红于二月花。",
        "忽如一夜春风来，千树万树梨花开。",
        "醉后不知天在水，满船清梦压星河。",
        "山光悦鸟性，潭影空人心。",
        "春风又绿江南岸，明月何时照我还。",
        "欲穷千里目，更上一层楼。",
        "沉舟侧畔千帆过，病树前头万木春。",
        "旧书不厌百回读，熟读深思子自知。",
        "少年易老学难成，一寸光阴不可轻。",
        "天街小雨润如酥，草色遥看近却无。",
        "几处早莺争暖树，谁家新燕啄春泥。",
        "最是一年春好处，绝胜烟柳满皇都。",
        "稻花香里说丰年，听取蛙声一片。",
        "江流天地外，山色有无中。",
        "清风徐来，水波不兴。",
    ]

    static func periodExtraPoems(for period: HomeDayPeriod) -> [String] {
        switch period {
        case .morning:
            [
                "春眠不觉晓，处处闻啼鸟。",
                "晨兴理荒秽，带月荷锄归。",
                "日出江花红胜火，春来江水绿如蓝。",
                "朝辞白帝彩云间，千里江陵一日还。",
            ]
        case .noon:
            [
                "绿树阴浓夏日长，楼台倒影入池塘。",
                "晴日暖风生麦气，绿阴幽草胜花时。",
                "水光潋滟晴方好，山色空蒙雨亦奇。",
            ]
        case .afternoon:
            [
                "一道残阳铺水中，半江瑟瑟半江红。",
                "山气日夕佳，飞鸟相与还。",
                "大漠孤烟直，长河落日圆。",
                "莫道桑榆晚，为霞尚满天。",
            ]
        case .night:
            [
                "海上生明月，天涯共此时。",
                "星垂平野阔，月涌大江流。",
                "野旷天低树，江清月近人。",
                "月出惊山鸟，时鸣春涧中。",
            ]
        }
    }

    static func poemPool(forDay day: String, period: HomeDayPeriod) -> [String] {
        let activeFestivals = festivals(forDay: day)
        if !activeFestivals.isEmpty {
            return activeFestivals.flatMap(\.poems)
        }
        return generalPoems + periodExtraPoems(for: period)
    }

    static func selectPoem(forDay day: String, period: HomeDayPeriod, seed: Int = 0) -> String {
        let pool = poemPool(forDay: day, period: period)
        guard !pool.isEmpty else { return "" }
        let baseHash = day.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        let index = ((baseHash &+ seed) % pool.count + pool.count) % pool.count
        return pool[index]
    }

    static func festivals(forDay day: String) -> [HomeHeroFestival] {
        guard let date = CampusClock.date(day) else { return [] }
        let calendar = CampusClock.calendar
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = comps.year, let month = comps.month, let dayOfMonth = comps.day else {
            return []
        }

        var result: [HomeHeroFestival] = []
        let lunarToday = toLunarDate(date: date)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: date),
           let lunarTomorrow = toLunarDate(date: tomorrow),
           !lunarTomorrow.isLeap, lunarTomorrow.month == 1, lunarTomorrow.day == 1 {
            result.append(.chuxi)
        }
        if let lunarToday, !lunarToday.isLeap {
            switch (lunarToday.month, lunarToday.day) {
            case (1, 1): result.append(.springFestival)
            case (1, 15): result.append(.lanternFestival)
            case (5, 5): result.append(.dragonBoat)
            case (7, 7): result.append(.qixi)
            case (8, 15): result.append(.midAutumn)
            case (9, 9): result.append(.doubleNinth)
            case (12, 8): result.append(.laba)
            default: break
            }
        }

        switch (month, dayOfMonth) {
        case (1, 1): result.append(.newYearDay)
        case (5, 1): result.append(.laborDay)
        case (5, 4): result.append(.youthDay)
        case (9, 10): result.append(.teachersDay)
        case (10, 1): result.append(.nationalDay)
        default: break
        }

        if let qm = qingmingDayOfMonth(year: year), month == 4, dayOfMonth == qm {
            result.append(.qingming)
        }
        if let ws = winterSolsticeDayOfMonth(year: year), month == 12, dayOfMonth == ws {
            result.append(.winterSolstice)
        }
        return result
    }

    private static func qingmingDayOfMonth(year: Int) -> Int? {
        guard (2000...2099).contains(year) else { return nil }
        let y = year % 100
        return Int(Double(y) * 0.2422 + 4.81) - y / 4
    }

    private static func winterSolsticeDayOfMonth(year: Int) -> Int? {
        guard (2000...2099).contains(year) else { return nil }
        if year == 2021 { return 21 }
        let y = year % 100
        return Int(Double(y) * 0.2422 + 21.94) - y / 4
    }

    // 2000-2100 lunar table (same bit encoding as Android HomeHeroPoems.kt)
    private static let lunarMinYear = 2000
    private static let lunarMaxYear = 2100
    private static let lunarInfo2000To2100: [Int] = [
        0x0c960, 0x0d954, 0x0d4a0, 0x0da50, 0x07552, 0x056a0, 0x0abb7, 0x025d0, 0x092d0, 0x0cab5,
        0x0a950, 0x0b4a0, 0x0baa4, 0x0ad50, 0x055d9, 0x04ba0, 0x0a5b0, 0x15176, 0x052b0, 0x0a930,
        0x07954, 0x06aa0, 0x0ad50, 0x05b52, 0x04b60, 0x0a6e6, 0x0a4e0, 0x0d260, 0x0ea65, 0x0d530,
        0x05aa0, 0x076a3, 0x096d0, 0x04afb, 0x04ad0, 0x0a4d0, 0x1d0b6, 0x0d250, 0x0d520, 0x0dd45,
        0x0b5a0, 0x056d0, 0x055b2, 0x049b0, 0x0a577, 0x0a4b0, 0x0aa50, 0x1b255, 0x06d20, 0x0ada0,
        0x14b63, 0x09370, 0x049f8, 0x04970, 0x064b0, 0x168a6, 0x0ea50, 0x06b20, 0x1a6c4, 0x0aae0,
        0x092e0, 0x0d2e3, 0x0c960, 0x0d557, 0x0d4a0, 0x0da50, 0x05d55, 0x056a0, 0x0a6d0, 0x055d4,
        0x052d0, 0x0a9b8, 0x0a950, 0x0b4a0, 0x0b6a6, 0x0ad50, 0x055a0, 0x0aba4, 0x0a5b0, 0x052b0,
        0x0b273, 0x06930, 0x07337, 0x06aa0, 0x0ad50, 0x14b55, 0x04b60, 0x0a570, 0x054e4, 0x0d260,
        0x0e968, 0x0d520, 0x0daa0, 0x16aa6, 0x056d0, 0x04ae0, 0x0a9d4, 0x0a4d0, 0x0d150, 0x0f252,
        0x0d520,
    ]

    static func toLunarDate(date: Date) -> HomeLunarDate? {
        guard let baseDate = CampusClock.date("2000-02-05") else { return nil }
        let start = CampusClock.calendar.startOfDay(for: baseDate)
        let target = CampusClock.calendar.startOfDay(for: date)
        guard var offset = CampusClock.calendar.dateComponents([.day], from: start, to: target).day,
              offset >= 0 else {
            return nil
        }

        var year = lunarMinYear
        while year <= lunarMaxYear {
            let days = lunarYearDays(year: year)
            if offset < days { break }
            offset -= days
            year += 1
        }
        guard year <= lunarMaxYear else { return nil }

        let leapMonth = lunarLeapMonth(year: year)
        var isLeap = false
        var month = 1
        while month <= 12 {
            let days = isLeap ? lunarLeapMonthDays(year: year) : lunarMonthDays(year: year, month: month)
            if offset < days { break }
            offset -= days
            if leapMonth > 0 && month == leapMonth && !isLeap {
                isLeap = true
            } else {
                if isLeap { isLeap = false }
                month += 1
            }
        }
        return HomeLunarDate(year: year, month: month, day: offset + 1, isLeap: isLeap)
    }

    private static func lunarYearDays(year: Int) -> Int {
        var sum = 348
        let info = lunarInfo2000To2100[year - lunarMinYear]
        var mask = 0x8000
        while mask > 0x0008 {
            if (info & mask) != 0 { sum += 1 }
            mask >>= 1
        }
        return sum + lunarLeapMonthDays(year: year)
    }

    private static func lunarLeapMonth(year: Int) -> Int {
        lunarInfo2000To2100[year - lunarMinYear] & 0x0F
    }

    private static func lunarLeapMonthDays(year: Int) -> Int {
        guard lunarLeapMonth(year: year) != 0 else { return 0 }
        return (lunarInfo2000To2100[year - lunarMinYear] & 0x10000) != 0 ? 30 : 29
    }

    private static func lunarMonthDays(year: Int, month: Int) -> Int {
        (lunarInfo2000To2100[year - lunarMinYear] & (0x10000 >> month)) != 0 ? 30 : 29
    }
}
