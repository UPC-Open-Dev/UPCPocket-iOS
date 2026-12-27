import Foundation

let diningDefaultBaseURL = "https://dining.upcpocket.cn"

enum DiningViewMode: String, CaseIterable, Identifiable, Sendable {
    case floorPlan = "真实地形"
    case list = "列表图览"
    var id: String { rawValue }
    var shortLabel: String { self == .floorPlan ? "地形" : "列表" }
}

enum DiningReviewSort: String, CaseIterable, Identifiable, Sendable {
    case latest
    case hot
    var id: String { rawValue }
    var label: String { self == .latest ? "最新" : "最热" }
}

enum DiningReportReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case spam = "SPAM"
    case inappropriate = "INAPPROPRIATE"
    case falseInfo = "FALSE_INFO"
    case privacy = "PRIVACY"
    case other = "OTHER"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spam: "垃圾广告"
        case .inappropriate: "不当内容"
        case .falseInfo: "失实信息"
        case .privacy: "泄露隐私"
        case .other: "其他问题"
        }
    }
}

struct DiningMeta: Codable, Equatable, Sendable {
    let serviceMode: String
    let imagesAllowed: Bool
    let maxImages: Int
    let powDifficulty: Int
    let allowedEmailDomains: [String]
    let smtpAvailable: Bool

    init(
        serviceMode: String = "NORMAL",
        imagesAllowed: Bool = true,
        maxImages: Int = 3,
        powDifficulty: Int = 16,
        allowedEmailDomains: [String] = defaultAllowedCommunityEmailDomains,
        smtpAvailable: Bool = false
    ) {
        self.serviceMode = serviceMode
        self.imagesAllowed = imagesAllowed
        self.maxImages = maxImages
        self.powDifficulty = powDifficulty
        self.allowedEmailDomains = allowedEmailDomains
        self.smtpAvailable = smtpAvailable
    }

    private enum CodingKeys: String, CodingKey {
        case serviceMode, imagesAllowed, maxImages, powDifficulty, allowedEmailDomains, smtpAvailable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serviceMode = try c.decodeIfPresent(String.self, forKey: .serviceMode) ?? "NORMAL"
        imagesAllowed = try c.decodeIfPresent(Bool.self, forKey: .imagesAllowed) ?? true
        maxImages = try c.decodeIfPresent(Int.self, forKey: .maxImages) ?? 3
        powDifficulty = try c.decodeIfPresent(Int.self, forKey: .powDifficulty) ?? 16
        allowedEmailDomains = try c.decodeIfPresent([String].self, forKey: .allowedEmailDomains)
            ?? defaultAllowedCommunityEmailDomains
        smtpAvailable = try c.decodeIfPresent(Bool.self, forKey: .smtpAvailable) ?? false
    }
}

struct DiningCampus: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let sortOrder: Int
    let enabled: Bool

    private enum CodingKeys: String, CodingKey { case id, name, sortOrder, enabled }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

struct DiningCanteen: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let campusId: String
    let name: String
    let subtitle: String
    let sortOrder: Int
    let enabled: Bool

    init(id: String, campusId: String = "", name: String, subtitle: String = "", sortOrder: Int = 0, enabled: Bool = true) {
        self.id = id
        self.campusId = campusId
        self.name = name
        self.subtitle = subtitle
        self.sortOrder = sortOrder
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey { case id, campusId, name, subtitle, sortOrder, enabled }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        campusId = try c.decodeIfPresent(String.self, forKey: .campusId) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

struct DiningFloorGroup: Codable, Equatable, Sendable {
    let index: Int
    let divider: String?

    init(index: Int = 0, divider: String? = nil) {
        self.index = index
        self.divider = divider
    }

    private enum CodingKeys: String, CodingKey { case index, divider }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        divider = try c.decodeIfPresent(String.self, forKey: .divider)
    }
}

struct DiningFloorSection: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let en: String
    let halal: Bool
    let groups: [DiningFloorGroup]

    init(id: String, label: String = "", en: String = "", halal: Bool = false, groups: [DiningFloorGroup] = []) {
        self.id = id
        self.label = label
        self.en = en
        self.halal = halal
        self.groups = groups
    }

    private enum CodingKeys: String, CodingKey { case id, label, en, halal, groups }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        en = try c.decodeIfPresent(String.self, forKey: .en) ?? ""
        halal = try c.decodeIfPresent(Bool.self, forKey: .halal) ?? false
        groups = try c.decodeIfPresent([DiningFloorGroup].self, forKey: .groups) ?? []
    }
}

struct DiningFloorLayout: Codable, Equatable, Sendable {
    let sections: [DiningFloorSection]

    init(sections: [DiningFloorSection] = []) {
        self.sections = sections
    }

    private enum CodingKeys: String, CodingKey { case sections }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sections = try c.decodeIfPresent([DiningFloorSection].self, forKey: .sections) ?? []
    }
}

struct DiningFloor: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let canteenId: String
    let code: String
    let title: String
    let subtitle: String
    let topType: String
    let layout: DiningFloorLayout
    let sortOrder: Int
    let enabled: Bool

    init(
        id: String,
        canteenId: String = "zhushan",
        code: String,
        title: String,
        subtitle: String = "",
        topType: String = "self",
        layout: DiningFloorLayout = DiningFloorLayout(),
        sortOrder: Int = 0,
        enabled: Bool = true
    ) {
        self.id = id
        self.canteenId = canteenId
        self.code = code
        self.title = title
        self.subtitle = subtitle
        self.topType = topType
        self.layout = layout
        self.sortOrder = sortOrder
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, canteenId, code, title, subtitle, topType, layout, sortOrder, enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        canteenId = try c.decodeIfPresent(String.self, forKey: .canteenId) ?? ""
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        topType = try c.decodeIfPresent(String.self, forKey: .topType) ?? "self"
        layout = try c.decodeIfPresent(DiningFloorLayout.self, forKey: .layout) ?? DiningFloorLayout()
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

struct DiningDish: Codable, Equatable, Identifiable, Sendable {
    let id: Int64
    let stallId: String
    let name: String
    let priceText: String
    let note: String
    let sortOrder: Int

    init(id: Int64 = 0, stallId: String = "", name: String, priceText: String = "", note: String = "", sortOrder: Int = 0) {
        self.id = id
        self.stallId = stallId
        self.name = name
        self.priceText = priceText
        self.note = note
        self.sortOrder = sortOrder
    }

    private enum CodingKeys: String, CodingKey { case id, stallId, name, priceText, note, sortOrder }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        stallId = try c.decodeIfPresent(String.self, forKey: .stallId) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        priceText = try c.decodeIfPresent(String.self, forKey: .priceText) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}

struct DiningStall: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let floorId: String
    let sectionId: String
    let groupIndex: Int
    let isTop: Bool
    let code: String
    let shortName: String
    let fullName: String
    let zone: String
    let category: String
    let status: String
    let spanHint: String
    let refPrice: Int
    let subtitle: String
    let summary: String
    let coverPhotoId: String
    let coverPhotoUrl: String
    let sortOrder: Int
    let avgScore: Double?
    let avgTaste: Double?
    let avgValue: Double?
    let avgSpeed: Double?
    let reviewCount: Int
    let updatedAt: Int64
    let dishes: [DiningDish]

    init(
        id: String,
        floorId: String,
        sectionId: String = "",
        groupIndex: Int = 0,
        isTop: Bool = false,
        code: String = "",
        shortName: String,
        fullName: String = "",
        zone: String = "",
        category: String = "OTHER",
        status: String = "OPEN",
        spanHint: String = "normal",
        refPrice: Int = 0,
        subtitle: String = "",
        summary: String = "",
        coverPhotoId: String = "",
        coverPhotoUrl: String = "",
        sortOrder: Int = 0,
        avgScore: Double? = nil,
        avgTaste: Double? = nil,
        avgValue: Double? = nil,
        avgSpeed: Double? = nil,
        reviewCount: Int = 0,
        updatedAt: Int64 = 0,
        dishes: [DiningDish] = []
    ) {
        self.id = id
        self.floorId = floorId
        self.sectionId = sectionId
        self.groupIndex = groupIndex
        self.isTop = isTop
        self.code = code
        self.shortName = shortName
        self.fullName = fullName
        self.zone = zone
        self.category = category
        self.status = status
        self.spanHint = spanHint
        self.refPrice = refPrice
        self.subtitle = subtitle
        self.summary = summary
        self.coverPhotoId = coverPhotoId
        self.coverPhotoUrl = coverPhotoUrl
        self.sortOrder = sortOrder
        self.avgScore = avgScore
        self.avgTaste = avgTaste
        self.avgValue = avgValue
        self.avgSpeed = avgSpeed
        self.reviewCount = reviewCount
        self.updatedAt = updatedAt
        self.dishes = dishes
    }

    private enum CodingKeys: String, CodingKey {
        case id, floorId, sectionId, groupIndex, isTop, code, shortName, fullName, zone
        case category, status, spanHint, refPrice, subtitle, summary, coverPhotoId, coverPhotoUrl
        case sortOrder, avgScore, avgTaste, avgValue, avgSpeed, reviewCount, updatedAt, dishes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        floorId = try c.decodeIfPresent(String.self, forKey: .floorId) ?? ""
        sectionId = try c.decodeIfPresent(String.self, forKey: .sectionId) ?? ""
        groupIndex = try c.decodeIfPresent(Int.self, forKey: .groupIndex) ?? 0
        isTop = try c.decodeIfPresent(Bool.self, forKey: .isTop) ?? false
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        shortName = try c.decodeIfPresent(String.self, forKey: .shortName) ?? ""
        fullName = try c.decodeIfPresent(String.self, forKey: .fullName) ?? ""
        zone = try c.decodeIfPresent(String.self, forKey: .zone) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "OTHER"
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "OPEN"
        spanHint = try c.decodeIfPresent(String.self, forKey: .spanHint) ?? "normal"
        refPrice = try c.decodeIfPresent(Int.self, forKey: .refPrice) ?? 0
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        coverPhotoId = try c.decodeIfPresent(String.self, forKey: .coverPhotoId) ?? ""
        coverPhotoUrl = try c.decodeIfPresent(String.self, forKey: .coverPhotoUrl) ?? ""
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        avgScore = try c.decodeIfPresent(Double.self, forKey: .avgScore)
        avgTaste = try c.decodeIfPresent(Double.self, forKey: .avgTaste)
        avgValue = try c.decodeIfPresent(Double.self, forKey: .avgValue)
        avgSpeed = try c.decodeIfPresent(Double.self, forKey: .avgSpeed)
        reviewCount = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        dishes = try c.decodeIfPresent([DiningDish].self, forKey: .dishes) ?? []
    }

    func applying(_ summary: DiningStallSummary) -> DiningStall {
        DiningStall(
            id: id,
            floorId: floorId,
            sectionId: sectionId,
            groupIndex: groupIndex,
            isTop: isTop,
            code: code,
            shortName: shortName,
            fullName: fullName,
            zone: zone,
            category: category,
            status: status,
            spanHint: spanHint,
            refPrice: refPrice,
            subtitle: subtitle,
            summary: self.summary,
            coverPhotoId: coverPhotoId,
            coverPhotoUrl: coverPhotoUrl,
            sortOrder: sortOrder,
            avgScore: summary.avgScore,
            avgTaste: summary.avgTaste,
            avgValue: summary.avgValue,
            avgSpeed: summary.avgSpeed,
            reviewCount: summary.reviewCount,
            updatedAt: summary.updatedAt,
            dishes: dishes
        )
    }
}

struct DiningStallSummary: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let avgScore: Double?
    let avgTaste: Double?
    let avgValue: Double?
    let avgSpeed: Double?
    let reviewCount: Int
    let updatedAt: Int64

    init(
        id: String,
        avgScore: Double? = nil,
        avgTaste: Double? = nil,
        avgValue: Double? = nil,
        avgSpeed: Double? = nil,
        reviewCount: Int = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.avgScore = avgScore
        self.avgTaste = avgTaste
        self.avgValue = avgValue
        self.avgSpeed = avgSpeed
        self.reviewCount = reviewCount
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, avgScore, avgTaste, avgValue, avgSpeed, reviewCount, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        avgScore = try c.decodeIfPresent(Double.self, forKey: .avgScore)
        avgTaste = try c.decodeIfPresent(Double.self, forKey: .avgTaste)
        avgValue = try c.decodeIfPresent(Double.self, forKey: .avgValue)
        avgSpeed = try c.decodeIfPresent(Double.self, forKey: .avgSpeed)
        reviewCount = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }
}

struct DiningStallDetail: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let floorId: String
    let code: String
    let shortName: String
    let fullName: String
    let zone: String
    let category: String
    let status: String
    let refPrice: Int
    let subtitle: String
    let summary: String
    let coverPhotoUrl: String
    let avgScore: Double?
    let avgTaste: Double?
    let avgValue: Double?
    let avgSpeed: Double?
    let reviewCount: Int
    let dishes: [DiningDish]
    let scoreDistribution: [Int: Int]

    private enum CodingKeys: String, CodingKey {
        case id, floorId, code, shortName, fullName, zone, category, status, refPrice
        case subtitle, summary, coverPhotoUrl, avgScore, avgTaste, avgValue, avgSpeed
        case reviewCount, dishes, scoreDistribution
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        floorId = try c.decodeIfPresent(String.self, forKey: .floorId) ?? ""
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        shortName = try c.decodeIfPresent(String.self, forKey: .shortName) ?? ""
        fullName = try c.decodeIfPresent(String.self, forKey: .fullName) ?? ""
        zone = try c.decodeIfPresent(String.self, forKey: .zone) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "OTHER"
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "OPEN"
        refPrice = try c.decodeIfPresent(Int.self, forKey: .refPrice) ?? 0
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        coverPhotoUrl = try c.decodeIfPresent(String.self, forKey: .coverPhotoUrl) ?? ""
        avgScore = try c.decodeIfPresent(Double.self, forKey: .avgScore)
        avgTaste = try c.decodeIfPresent(Double.self, forKey: .avgTaste)
        avgValue = try c.decodeIfPresent(Double.self, forKey: .avgValue)
        avgSpeed = try c.decodeIfPresent(Double.self, forKey: .avgSpeed)
        reviewCount = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        dishes = try c.decodeIfPresent([DiningDish].self, forKey: .dishes) ?? []
        if let rawDist = try? c.decodeIfPresent([String: Int].self, forKey: .scoreDistribution) {
            var mapped: [Int: Int] = [:]
            for (k, v) in rawDist {
                if let intKey = Int(k) { mapped[intKey] = v }
            }
            scoreDistribution = mapped
        } else {
            scoreDistribution = (try? c.decodeIfPresent([Int: Int].self, forKey: .scoreDistribution)) ?? [:]
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(floorId, forKey: .floorId)
        try c.encode(code, forKey: .code)
        try c.encode(shortName, forKey: .shortName)
        try c.encode(fullName, forKey: .fullName)
        try c.encode(zone, forKey: .zone)
        try c.encode(category, forKey: .category)
        try c.encode(status, forKey: .status)
        try c.encode(refPrice, forKey: .refPrice)
        try c.encode(subtitle, forKey: .subtitle)
        try c.encode(summary, forKey: .summary)
        try c.encode(coverPhotoUrl, forKey: .coverPhotoUrl)
        try c.encodeIfPresent(avgScore, forKey: .avgScore)
        try c.encodeIfPresent(avgTaste, forKey: .avgTaste)
        try c.encodeIfPresent(avgValue, forKey: .avgValue)
        try c.encodeIfPresent(avgSpeed, forKey: .avgSpeed)
        try c.encode(reviewCount, forKey: .reviewCount)
        try c.encode(dishes, forKey: .dishes)
        let strDist = Dictionary(uniqueKeysWithValues: scoreDistribution.map { (String($0.key), $0.value) })
        try c.encode(strDist, forKey: .scoreDistribution)
    }
}

struct DiningCatalogSnapshot: Codable, Equatable, Sendable {
    let version: String
    let campuses: [DiningCampus]
    let canteens: [DiningCanteen]
    let floors: [DiningFloor]
    let stalls: [DiningStall]

    init(
        version: String = "",
        campuses: [DiningCampus] = [],
        canteens: [DiningCanteen] = [],
        floors: [DiningFloor] = [],
        stalls: [DiningStall] = []
    ) {
        self.version = version
        self.campuses = campuses
        self.canteens = canteens
        self.floors = floors
        self.stalls = stalls
    }

    private enum CodingKeys: String, CodingKey { case version, campuses, canteens, floors, stalls }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        campuses = try c.decodeIfPresent([DiningCampus].self, forKey: .campuses) ?? []
        canteens = try c.decodeIfPresent([DiningCanteen].self, forKey: .canteens) ?? []
        floors = try c.decodeIfPresent([DiningFloor].self, forKey: .floors) ?? []
        stalls = try c.decodeIfPresent([DiningStall].self, forKey: .stalls) ?? []
    }
}

struct DiningReviewImage: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let sortOrder: Int
    let width: Int
    let height: Int
    let fullUrl: String
    let thumbUrl: String

    private enum CodingKeys: String, CodingKey { case id, sortOrder, width, height, fullUrl, thumbUrl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        fullUrl = try c.decodeIfPresent(String.self, forKey: .fullUrl) ?? ""
        thumbUrl = try c.decodeIfPresent(String.self, forKey: .thumbUrl) ?? ""
    }
}

struct DiningReview: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let stallId: String
    let stallName: String
    let userId: String
    let authorNickname: String
    let tasteScore: Int
    let valueScore: Int
    let speedScore: Int
    let overallScore: Double
    let content: String
    let spentYuan: Double?
    let recommendedDish: String
    let status: String
    let moderationReason: String
    let likeCount: Int
    let reportCount: Int
    let likedByMe: Bool
    let isMine: Bool
    let images: [DiningReviewImage]
    let createdAt: Int64
    let updatedAt: Int64

    init(
        id: String,
        stallId: String,
        stallName: String = "",
        userId: String = "",
        authorNickname: String = "",
        tasteScore: Int,
        valueScore: Int,
        speedScore: Int,
        overallScore: Double,
        content: String,
        spentYuan: Double? = nil,
        recommendedDish: String = "",
        status: String = "PUBLISHED",
        moderationReason: String = "",
        likeCount: Int = 0,
        reportCount: Int = 0,
        likedByMe: Bool = false,
        isMine: Bool = false,
        images: [DiningReviewImage] = [],
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.stallId = stallId
        self.stallName = stallName
        self.userId = userId
        self.authorNickname = authorNickname
        self.tasteScore = tasteScore
        self.valueScore = valueScore
        self.speedScore = speedScore
        self.overallScore = overallScore
        self.content = content
        self.spentYuan = spentYuan
        self.recommendedDish = recommendedDish
        self.status = status
        self.moderationReason = moderationReason
        self.likeCount = likeCount
        self.reportCount = reportCount
        self.likedByMe = likedByMe
        self.isMine = isMine
        self.images = images
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, stallId, stallName, userId, authorNickname, tasteScore, valueScore, speedScore
        case overallScore, content, spentYuan, recommendedDish, status, moderationReason
        case likeCount, reportCount, likedByMe, isMine, images, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        stallId = try c.decodeIfPresent(String.self, forKey: .stallId) ?? ""
        stallName = try c.decodeIfPresent(String.self, forKey: .stallName) ?? ""
        userId = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        authorNickname = try c.decodeIfPresent(String.self, forKey: .authorNickname) ?? ""
        tasteScore = try c.decodeIfPresent(Int.self, forKey: .tasteScore) ?? 0
        valueScore = try c.decodeIfPresent(Int.self, forKey: .valueScore) ?? 0
        speedScore = try c.decodeIfPresent(Int.self, forKey: .speedScore) ?? 0
        overallScore = try c.decodeIfPresent(Double.self, forKey: .overallScore) ?? 0
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        spentYuan = try c.decodeIfPresent(Double.self, forKey: .spentYuan)
        recommendedDish = try c.decodeIfPresent(String.self, forKey: .recommendedDish) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "PUBLISHED"
        moderationReason = try c.decodeIfPresent(String.self, forKey: .moderationReason) ?? ""
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount) ?? 0
        reportCount = try c.decodeIfPresent(Int.self, forKey: .reportCount) ?? 0
        likedByMe = try c.decodeIfPresent(Bool.self, forKey: .likedByMe) ?? false
        isMine = try c.decodeIfPresent(Bool.self, forKey: .isMine) ?? false
        images = try c.decodeIfPresent([DiningReviewImage].self, forKey: .images) ?? []
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }

    func withLike(liked: Bool, likeCount: Int) -> DiningReview {
        DiningReview(
            id: id,
            stallId: stallId,
            stallName: stallName,
            userId: userId,
            authorNickname: authorNickname,
            tasteScore: tasteScore,
            valueScore: valueScore,
            speedScore: speedScore,
            overallScore: overallScore,
            content: content,
            spentYuan: spentYuan,
            recommendedDish: recommendedDish,
            status: status,
            moderationReason: moderationReason,
            likeCount: likeCount,
            reportCount: reportCount,
            likedByMe: liked,
            isMine: isMine,
            images: images,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

struct DiningReviewPage: Codable, Equatable, Sendable {
    let items: [DiningReview]
    let nextCursor: String

    private enum CodingKeys: String, CodingKey { case items, nextCursor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([DiningReview].self, forKey: .items) ?? []
        nextCursor = try c.decodeIfPresent(String.self, forKey: .nextCursor) ?? ""
    }
}

struct DiningReviewWriteResponse: Codable, Equatable, Sendable {
    let review: DiningReview
    let stallSummary: DiningStallSummary
    let message: String

    private enum CodingKeys: String, CodingKey { case review, stallSummary, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        review = try c.decode(DiningReview.self, forKey: .review)
        stallSummary = try c.decode(DiningStallSummary.self, forKey: .stallSummary)
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

struct DiningDeleteResponse: Codable, Equatable, Sendable {
    let deleted: Bool
    let stallSummary: DiningStallSummary

    private enum CodingKeys: String, CodingKey { case deleted, stallSummary }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? true
        stallSummary = try c.decode(DiningStallSummary.self, forKey: .stallSummary)
    }
}

struct DiningLikeResponse: Codable, Equatable, Sendable {
    let liked: Bool
    let likeCount: Int
}

struct DiningFavoritesResponse: Codable, Equatable, Sendable {
    let stallIds: [String]

    private enum CodingKeys: String, CodingKey { case stallIds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stallIds = try c.decodeIfPresent([String].self, forKey: .stallIds) ?? []
    }
}

struct DiningReportResponse: Codable, Equatable, Sendable {
    let accepted: Bool
    let folded: Bool

    private enum CodingKeys: String, CodingKey { case accepted, folded }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? true
        folded = try c.decodeIfPresent(Bool.self, forKey: .folded) ?? false
    }
}

struct DiningReviewDraft: Equatable, Sendable {
    var tasteScore: Int
    var valueScore: Int
    var speedScore: Int
    var content: String
    var spentYuanText: String = ""
    var recommendedDish: String = ""
    var keepImageIds: [String] = []
}

struct DiningError: Error, Equatable, Sendable {
    let code: String
    let message: String
    let retryAfterSeconds: Int
    let httpStatus: Int

    init(code: String, message: String, retryAfterSeconds: Int = 0, httpStatus: Int = 0) {
        self.code = code
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
        self.httpStatus = httpStatus
    }
}

enum DiningResult<T: Sendable>: Sendable {
    case success(T)
    case failure(DiningError)
}

enum DiningCatalogResult: Sendable {
    case updated(snapshot: DiningCatalogSnapshot, etag: String)
    case notModified
    case failure(DiningError)
}

func diningCategoryLabel(_ category: String) -> String {
    switch category.uppercased() {
    case "SELF": "自选"
    case "RICE": "米饭"
    case "NOODLE": "面粉"
    case "DRINK": "饮品"
    case "HALAL": "清真"
    case "CLOSED": "暂闭"
    case "EMPTY": "空窗"
    default: "其他"
    }
}

func diningReviewStatusLabel(_ status: String) -> String {
    switch status {
    case "PUBLISHED": "已发布"
    case "PENDING_REVIEW": "审核中"
    case "FOLDED_BY_REPORTS": "已折叠"
    case "REJECTED": "未通过"
    case "REMOVED": "已删除"
    default: status
    }
}

func formatDiningRatingBadge(_ stall: DiningStall) -> String {
    if let avg = stall.avgScore, stall.reviewCount > 0 {
        return String(format: "★ %.1f (%d)", locale: Locale(identifier: "en_US_POSIX"), avg, stall.reviewCount)
    }
    return "暂无评价"
}

func validateDiningReviewDraft(
    _ draft: DiningReviewDraft,
    maxImages: Int = 3,
    newImageCount: Int = 0
) -> (error: String?, spentYuan: Double?) {
    guard (1...5).contains(draft.tasteScore),
          (1...5).contains(draft.valueScore),
          (1...5).contains(draft.speedScore)
    else {
        return ("请为口味、性价比与出餐速度各打 1–5 星", nil)
    }
    let contentLen = draft.content.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    guard (5...500).contains(contentLen) else {
        return ("评价正文需为 5–500 个字符", nil)
    }
    let dishLen = draft.recommendedDish.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    if dishLen > 40 {
        return ("推荐菜名称不能超过 40 个字符", nil)
    }
    if draft.keepImageIds.count + newImageCount > maxImages {
        return ("最多附带 \(maxImages) 张图片", nil)
    }
    let priceText = draft.spentYuanText.trimmingCharacters(in: .whitespacesAndNewlines)
    if priceText.isEmpty {
        return (nil, nil)
    }
    guard let value = Double(priceText), value.isFinite, value > 0, value <= 500 else {
        return ("人均消费需为 0–500 之间的数字", nil)
    }
    return (nil, value)
}

func diningErrorMessage(code: String, fallback: String = "") -> String {
    let cleanFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    switch code {
    case "INVALID_REQUEST": return "请求格式不正确"
    case "VALIDATION_FAILED": return cleanFallback.isEmpty ? "输入内容不符合要求" : cleanFallback
    case "EMAIL_DOMAIN_NOT_ALLOWED": return "仅支持中国石油大学校园邮箱（@s.upc.edu.cn / @upc.edu.cn）"
    case "OTP_INVALID": return "验证码不正确"
    case "OTP_EXPIRED": return "验证码已过期，请重新获取"
    case "OTP_ATTEMPTS_EXCEEDED": return "验证码错误次数过多，已失效，请重新获取"
    case "SMTP_QUOTA_EXCEEDED": return "今日验证码发送已达上限，请明日再试"
    case "SMTP_UNAVAILABLE": return "验证码邮件服务暂时不可用，请稍后再试"
    case "AUTH_REQUIRED": return "请先登录校园评价账号"
    case "INVALID_CREDENTIALS": return "邮箱或密码错误"
    case "USER_MUTED": return "账号禁言中，暂不可发布或修改评价"
    case "USER_BANNED": return "账号已被封禁"
    case "NICKNAME_BLOCKED": return "昵称包含不支持的词汇"
    case "POW_INVALID", "POW_EXPIRED": return "安全验证未通过或已过期，请重试"
    case "RATE_LIMITED": return "操作过于频繁，请稍后再试"
    case "SOURCE_BANNED": return "当前网络已被临时限制访问"
    case "CONTENT_BLOCKED": return "内容包含不支持的词汇，请修改后重试"
    case "DUPLICATE_REVIEW": return "你已评价过该档口，请直接编辑原评价"
    case "IMAGE_TOO_LARGE": return "单张图片超出大小限制"
    case "IMAGE_INVALID": return "图片格式不受支持或尺寸异常"
    case "IMAGE_LIMIT_EXCEEDED": return "超出最大图片数量"
    case "STORAGE_QUOTA_EXCEEDED": return "服务端图片存储已满，请先提交纯文字评价"
    case "IMAGES_DISABLED": return "当前仅开放纯文字评价"
    case "SERVICE_READ_ONLY": return "服务当前处于只读维护状态"
    case "STALL_NOT_FOUND": return "未找到该档口"
    case "REVIEW_NOT_FOUND": return "未找到该评价或已下架"
    case "FORBIDDEN": return "无权执行此操作"
    case "ALREADY_REPORTED": return "你或当前网络已举报过该评价"
    case "NETWORK_ERROR": return "网络连接失败，请稍后重试"
    default: return cleanFallback.isEmpty ? "网络或服务暂时不可用，请稍后重试" : cleanFallback
    }
}
