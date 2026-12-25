import Foundation

let lostFoundDefaultBaseURL = "https://lostfound.upcpocket.cn"
let lostFoundMaxImages = 3
let lostFoundRetentionDays = 7

enum LostFoundPostType: String, CaseIterable, Identifiable, Codable, Sendable {
    case lost = "LOST"
    case found = "FOUND"

    var id: Self { self }

    var label: String {
        switch self {
        case .lost: "寻物"
        case .found: "招领"
        }
    }
}

enum LostFoundCampus: String, CaseIterable, Identifiable, Codable, Sendable {
    case tangdaowan = "TANGDAOWAN"
    case guzhenkou = "GUZHENKOU"

    var id: Self { self }

    var label: String {
        switch self {
        case .tangdaowan: "唐岛湾"
        case .guzhenkou: "古镇口"
        }
    }

    init(campusChoice: CampusChoice) {
        switch campusChoice {
        case .tangdaowan: self = .tangdaowan
        case .guzhenkou: self = .guzhenkou
        }
    }
}

enum LostFoundCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case campusCard = "CAMPUS_CARD"
    case electronics = "ELECTRONICS"
    case keys = "KEYS"
    case books = "BOOKS"
    case bottleUmbrella = "BOTTLE_UMBRELLA"
    case clothingBag = "CLOTHING_BAG"
    case other = "OTHER"

    var id: Self { self }

    var label: String {
        switch self {
        case .campusCard: "校园卡与证件"
        case .electronics: "电子数码"
        case .keys: "钥匙与门禁"
        case .books: "书本与文具"
        case .bottleUmbrella: "水杯与雨伞"
        case .clothingBag: "服饰与包袋"
        case .other: "其他"
        }
    }
}

enum LostFoundPostStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case published = "PUBLISHED"
    case pendingReview = "PENDING_REVIEW"
    case foldedByReports = "FOLDED_BY_REPORTS"
    case rejected = "REJECTED"
    case resolved = "RESOLVED"
    case removed = "REMOVED"
    case expired = "EXPIRED"

    var id: Self { self }

    var label: String {
        switch self {
        case .published: "已发布"
        case .pendingReview: "审核中"
        case .foldedByReports: "已被举报折叠"
        case .rejected: "未通过审核"
        case .resolved: "已找回/已归还"
        case .removed: "已下架"
        case .expired: "已过期"
        }
    }
}

enum LostFoundServiceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case normal = "NORMAL"
    case preReviewAll = "PRE_REVIEW_ALL"
    case textOnly = "TEXT_ONLY"
    case readOnly = "READ_ONLY"

    var id: Self { self }

    var label: String {
        switch self {
        case .normal: "正常"
        case .preReviewAll: "全量先审"
        case .textOnly: "仅支持纯文字"
        case .readOnly: "只读维护"
        }
    }
}

enum LostFoundReportReason: String, CaseIterable, Identifiable, Codable, Sendable {
    case spam = "SPAM"
    case inappropriate = "INAPPROPRIATE"
    case scam = "SCAM"
    case privacy = "PRIVACY"
    case other = "OTHER"

    var id: Self { self }

    var label: String {
        switch self {
        case .spam: "垃圾广告"
        case .inappropriate: "违规或不当内容"
        case .scam: "诈骗或引流"
        case .privacy: "泄露他人隐私"
        case .other: "其他"
        }
    }
}

enum LostFoundErrorCode: String, CaseIterable, Codable, Sendable {
    case invalidRequest = "INVALID_REQUEST"
    case validationFailed = "VALIDATION_FAILED"
    case powInvalid = "POW_INVALID"
    case powExpired = "POW_EXPIRED"
    case rateLimited = "RATE_LIMITED"
    case sourceBanned = "SOURCE_BANNED"
    case contentBlocked = "CONTENT_BLOCKED"
    case imageTooLarge = "IMAGE_TOO_LARGE"
    case imageInvalid = "IMAGE_INVALID"
    case imageLimitExceeded = "IMAGE_LIMIT_EXCEEDED"
    case storageQuotaExceeded = "STORAGE_QUOTA_EXCEEDED"
    case imagesDisabled = "IMAGES_DISABLED"
    case serviceReadOnly = "SERVICE_READ_ONLY"
    case postNotFound = "POST_NOT_FOUND"
    case postExpired = "POST_EXPIRED"
    case invalidManageToken = "INVALID_MANAGE_TOKEN"
    case alreadyReported = "ALREADY_REPORTED"
    case networkError = "NETWORK_ERROR"
    case invalidResponse = "INVALID_RESPONSE"
    case internalError = "INTERNAL_ERROR"
    case unknown = "UNKNOWN"

    static func fromRaw(_ raw: String?) -> LostFoundErrorCode {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return .unknown
        }
        return LostFoundErrorCode(rawValue: trimmed) ?? .unknown
    }
}

struct LostFoundFailure: Error, Equatable, Sendable {
    let code: LostFoundErrorCode
    let message: String
    let retryAfterSeconds: Int

    init(code: LostFoundErrorCode, message: String, retryAfterSeconds: Int = 0) {
        self.code = code
        self.message = message
        self.retryAfterSeconds = retryAfterSeconds
    }
}

typealias LostFoundResult<T: Sendable> = Result<T, LostFoundFailure>

struct LostFoundMeta: Codable, Equatable, Sendable {
    let serviceMode: LostFoundServiceMode
    let imagesAllowed: Bool
    let maxImages: Int
    let categories: [LostFoundCategory]
    let campuses: [LostFoundCampus]
    let powDifficulty: Int
    let retentionDays: Int

    init(
        serviceMode: LostFoundServiceMode = .normal,
        imagesAllowed: Bool = true,
        maxImages: Int = lostFoundMaxImages,
        categories: [LostFoundCategory] = LostFoundCategory.allCases,
        campuses: [LostFoundCampus] = LostFoundCampus.allCases,
        powDifficulty: Int = 16,
        retentionDays: Int = lostFoundRetentionDays
    ) {
        self.serviceMode = serviceMode
        self.imagesAllowed = imagesAllowed
        self.maxImages = maxImages
        self.categories = categories
        self.campuses = campuses
        self.powDifficulty = powDifficulty
        self.retentionDays = retentionDays
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serviceMode = try c.decodeIfPresent(LostFoundServiceMode.self, forKey: .serviceMode) ?? .normal
        imagesAllowed = try c.decodeIfPresent(Bool.self, forKey: .imagesAllowed) ?? true
        maxImages = try c.decodeIfPresent(Int.self, forKey: .maxImages) ?? lostFoundMaxImages
        categories = try c.decodeIfPresent([LostFoundCategory].self, forKey: .categories) ?? LostFoundCategory.allCases
        campuses = try c.decodeIfPresent([LostFoundCampus].self, forKey: .campuses) ?? LostFoundCampus.allCases
        powDifficulty = try c.decodeIfPresent(Int.self, forKey: .powDifficulty) ?? 16
        retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? lostFoundRetentionDays
    }
}

struct LostFoundChallenge: Codable, Equatable, Sendable {
    let challengeId: String
    let nonce: String
    let difficulty: Int
    let issuedAt: Int64
    let expiresAt: Int64
    let signature: String
    let token: String

    init(
        challengeId: String,
        nonce: String,
        difficulty: Int,
        issuedAt: Int64,
        expiresAt: Int64,
        signature: String,
        token: String
    ) {
        self.challengeId = challengeId
        self.nonce = nonce
        self.difficulty = difficulty
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.signature = signature
        self.token = token
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        challengeId = try c.decodeIfPresent(String.self, forKey: .challengeId) ?? ""
        nonce = try c.decodeIfPresent(String.self, forKey: .nonce) ?? ""
        difficulty = try c.decodeIfPresent(Int.self, forKey: .difficulty) ?? 16
        issuedAt = try c.decodeIfPresent(Int64.self, forKey: .issuedAt) ?? 0
        expiresAt = try c.decodeIfPresent(Int64.self, forKey: .expiresAt) ?? 0
        signature = try c.decodeIfPresent(String.self, forKey: .signature) ?? ""
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
    }
}

struct LostFoundPostSummary: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let type: LostFoundPostType
    let campus: LostFoundCampus
    let category: LostFoundCategory
    let title: String
    let description: String
    let location: String
    let occurredAt: String
    let hasContact: Bool
    let hasPickupLocation: Bool
    let thumbnailUrl: String
    let imageCount: Int
    let createdAt: Int64
    let expiresAt: Int64

    init(
        id: String,
        type: LostFoundPostType,
        campus: LostFoundCampus,
        category: LostFoundCategory,
        title: String,
        description: String = "",
        location: String,
        occurredAt: String = "",
        hasContact: Bool = false,
        hasPickupLocation: Bool = false,
        thumbnailUrl: String = "",
        imageCount: Int = 0,
        createdAt: Int64,
        expiresAt: Int64
    ) {
        self.id = id
        self.type = type
        self.campus = campus
        self.category = category
        self.title = title
        self.description = description
        self.location = location
        self.occurredAt = occurredAt
        self.hasContact = hasContact
        self.hasPickupLocation = hasPickupLocation
        self.thumbnailUrl = thumbnailUrl
        self.imageCount = imageCount
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(LostFoundPostType.self, forKey: .type)
        campus = try c.decode(LostFoundCampus.self, forKey: .campus)
        category = try c.decode(LostFoundCategory.self, forKey: .category)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        location = try c.decode(String.self, forKey: .location)
        occurredAt = try c.decodeIfPresent(String.self, forKey: .occurredAt) ?? ""
        hasContact = try c.decodeIfPresent(Bool.self, forKey: .hasContact) ?? false
        hasPickupLocation = try c.decodeIfPresent(Bool.self, forKey: .hasPickupLocation) ?? false
        thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl) ?? ""
        imageCount = try c.decodeIfPresent(Int.self, forKey: .imageCount) ?? 0
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        expiresAt = try c.decode(Int64.self, forKey: .expiresAt)
    }
}

struct LostFoundImageView: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let width: Int
    let height: Int
    let thumbUrl: String
    let fullUrl: String

    init(id: String, width: Int = 0, height: Int = 0, thumbUrl: String, fullUrl: String) {
        self.id = id
        self.width = width
        self.height = height
        self.thumbUrl = thumbUrl
        self.fullUrl = fullUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        thumbUrl = try c.decode(String.self, forKey: .thumbUrl)
        fullUrl = try c.decode(String.self, forKey: .fullUrl)
    }
}

struct LostFoundPostDetail: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let type: LostFoundPostType
    let campus: LostFoundCampus
    let category: LostFoundCategory
    let title: String
    let description: String
    let location: String
    let contact: String
    let pickupLocation: String
    let occurredAt: String
    let images: [LostFoundImageView]
    let createdAt: Int64
    let expiresAt: Int64

    init(
        id: String,
        type: LostFoundPostType,
        campus: LostFoundCampus,
        category: LostFoundCategory,
        title: String,
        description: String = "",
        location: String,
        contact: String = "",
        pickupLocation: String = "",
        occurredAt: String = "",
        images: [LostFoundImageView] = [],
        createdAt: Int64,
        expiresAt: Int64
    ) {
        self.id = id
        self.type = type
        self.campus = campus
        self.category = category
        self.title = title
        self.description = description
        self.location = location
        self.contact = contact
        self.pickupLocation = pickupLocation
        self.occurredAt = occurredAt
        self.images = images
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(LostFoundPostType.self, forKey: .type)
        campus = try c.decode(LostFoundCampus.self, forKey: .campus)
        category = try c.decode(LostFoundCategory.self, forKey: .category)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        location = try c.decode(String.self, forKey: .location)
        contact = try c.decodeIfPresent(String.self, forKey: .contact) ?? ""
        pickupLocation = try c.decodeIfPresent(String.self, forKey: .pickupLocation) ?? ""
        occurredAt = try c.decodeIfPresent(String.self, forKey: .occurredAt) ?? ""
        images = try c.decodeIfPresent([LostFoundImageView].self, forKey: .images) ?? []
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        expiresAt = try c.decode(Int64.self, forKey: .expiresAt)
    }
}

struct LostFoundCreatePayload: Codable, Equatable, Sendable {
    let type: LostFoundPostType
    let campus: LostFoundCampus
    let category: LostFoundCategory
    let title: String
    let description: String
    let location: String
    let contact: String
    let pickupLocation: String
    let occurredAt: String
}

struct CompressedUploadImage: Identifiable, Equatable, Sendable {
    let id: String
    let data: Data
    let mimeType: String
    let fileName: String
    let width: Int
    let height: Int
}

struct LostFoundCreateDraft: Equatable, Sendable {
    let type: LostFoundPostType
    let campus: LostFoundCampus
    let category: LostFoundCategory
    let title: String
    let description: String
    let location: String
    let contact: String
    let pickupLocation: String
    let occurredAt: String
    let images: [CompressedUploadImage]

    init(
        type: LostFoundPostType,
        campus: LostFoundCampus,
        category: LostFoundCategory,
        title: String,
        description: String = "",
        location: String,
        contact: String = "",
        pickupLocation: String = "",
        occurredAt: String = "",
        images: [CompressedUploadImage] = []
    ) {
        self.type = type
        self.campus = campus
        self.category = category
        self.title = title
        self.description = description
        self.location = location
        self.contact = contact
        self.pickupLocation = pickupLocation
        self.occurredAt = occurredAt
        self.images = images
    }
}

struct LostFoundCreateResponse: Codable, Equatable, Sendable {
    let id: String
    let status: LostFoundPostStatus
    let createdAt: Int64
    let expiresAt: Int64
    let manageToken: String
    let notice: String

    init(
        id: String,
        status: LostFoundPostStatus,
        createdAt: Int64,
        expiresAt: Int64,
        manageToken: String,
        notice: String = ""
    ) {
        self.id = id
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.manageToken = manageToken
        self.notice = notice
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(LostFoundPostStatus.self, forKey: .status)
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        expiresAt = try c.decode(Int64.self, forKey: .expiresAt)
        manageToken = try c.decode(String.self, forKey: .manageToken)
        notice = try c.decodeIfPresent(String.self, forKey: .notice) ?? ""
    }
}

struct LostFoundMyPostRecord: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let manageToken: String
    let type: LostFoundPostType
    let campus: LostFoundCampus
    let category: LostFoundCategory
    let title: String
    var status: LostFoundPostStatus
    let createdAt: Int64
    var expiresAt: Int64
    var reportCount: Int

    init(
        id: String,
        manageToken: String,
        type: LostFoundPostType,
        campus: LostFoundCampus,
        category: LostFoundCategory,
        title: String,
        status: LostFoundPostStatus,
        createdAt: Int64,
        expiresAt: Int64,
        reportCount: Int = 0
    ) {
        self.id = id
        self.manageToken = manageToken
        self.type = type
        self.campus = campus
        self.category = category
        self.title = title
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.reportCount = reportCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        manageToken = try c.decode(String.self, forKey: .manageToken)
        type = try c.decode(LostFoundPostType.self, forKey: .type)
        campus = try c.decode(LostFoundCampus.self, forKey: .campus)
        category = try c.decode(LostFoundCategory.self, forKey: .category)
        title = try c.decode(String.self, forKey: .title)
        status = try c.decode(LostFoundPostStatus.self, forKey: .status)
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        expiresAt = try c.decode(Int64.self, forKey: .expiresAt)
        reportCount = try c.decodeIfPresent(Int.self, forKey: .reportCount) ?? 0
    }
}

struct LostFoundMyPostStatusRequestItem: Codable, Equatable, Sendable {
    let id: String
    let manageToken: String
}

struct LostFoundMyPostStatusItem: Codable, Equatable, Sendable {
    let id: String
    let status: LostFoundPostStatus
    let expiresAt: Int64
    let reportCount: Int

    init(id: String, status: LostFoundPostStatus, expiresAt: Int64 = 0, reportCount: Int = 0) {
        self.id = id
        self.status = status
        self.expiresAt = expiresAt
        self.reportCount = reportCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(LostFoundPostStatus.self, forKey: .status)
        expiresAt = try c.decodeIfPresent(Int64.self, forKey: .expiresAt) ?? 0
        reportCount = try c.decodeIfPresent(Int.self, forKey: .reportCount) ?? 0
    }
}

struct LostFoundReportResult: Codable, Equatable, Sendable {
    let accepted: Bool
    let folded: Bool

    init(accepted: Bool, folded: Bool) {
        self.accepted = accepted
        self.folded = folded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
        folded = try c.decodeIfPresent(Bool.self, forKey: .folded) ?? false
    }
}

struct LostFoundResolveResponse: Codable, Equatable, Sendable {
    let id: String
    let status: LostFoundPostStatus
    let resolvedAt: Int64

    init(id: String, status: LostFoundPostStatus, resolvedAt: Int64 = 0) {
        self.id = id
        self.status = status
        self.resolvedAt = resolvedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        status = try c.decode(LostFoundPostStatus.self, forKey: .status)
        resolvedAt = try c.decodeIfPresent(Int64.self, forKey: .resolvedAt) ?? 0
    }
}

struct LostFoundFeedPage: Equatable, Sendable {
    let items: [LostFoundPostSummary]
    let nextCursor: String
}

func lostFoundRuneLength(_ text: String) -> Int {
    text.unicodeScalars.count
}

private func containsIllegalControl(_ text: String, allowNewline: Bool) -> Bool {
    for scalar in text.unicodeScalars {
        if scalar.value == 0x0A || scalar.value == 0x0D || scalar.value == 0x09 {
            if !allowNewline { return true }
            continue
        }
        if scalar.value == 0 || scalar.properties.generalCategory == .control {
            return true
        }
    }
    return false
}

/// Mirrors server-side validation rules so users get immediate feedback before computing PoW.
func lostFoundValidateCreateDraft(_ draft: LostFoundCreateDraft) -> String? {
    let title = draft.title
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\r\n", with: "\n")
    if title.isEmpty { return "请填写标题" }
    if containsIllegalControl(title, allowNewline: false) { return "标题包含不支持的控制字符" }
    let titleLen = lostFoundRuneLength(title)
    if titleLen < 2 || titleLen > 60 { return "标题长度须在 2–60 个字之间" }

    let desc = draft.description
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\r\n", with: "\n")
    if !desc.isEmpty {
        if containsIllegalControl(desc, allowNewline: true) { return "详细说明包含不支持的控制字符" }
        if lostFoundRuneLength(desc) > 400 { return "详细说明不能超过 400 个字" }
    }

    let locLabel = draft.type == .found ? "拾获地点" : "遗失地点"
    let location = draft.location
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\r\n", with: "\n")
    if location.isEmpty { return "请填写\(locLabel)" }
    if containsIllegalControl(location, allowNewline: false) { return "\(locLabel)包含不支持的控制字符" }
    let locLen = lostFoundRuneLength(location)
    if locLen < 2 || locLen > 80 { return "\(locLabel)长度须在 2–80 个字之间" }

    let contact = draft.contact
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\r\n", with: "\n")
    if !contact.isEmpty {
        if containsIllegalControl(contact, allowNewline: false) { return "联系方式包含不支持的控制字符" }
        let len = lostFoundRuneLength(contact)
        if len < 4 || len > 80 { return "联系方式长度须在 4–80 个字之间" }
    }

    let pickup = draft.pickupLocation
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\r\n", with: "\n")
    if draft.type == .found {
        if !pickup.isEmpty {
            if containsIllegalControl(pickup, allowNewline: false) { return "暂存/领取地点包含不支持的控制字符" }
            let len = lostFoundRuneLength(pickup)
            if len < 2 || len > 80 { return "暂存/领取地点长度须在 2–80 个字之间" }
        }
        if contact.isEmpty && pickup.isEmpty {
            return "招领时联系方式与暂存/领取地点至少填写一项"
        }
    } else if contact.isEmpty {
        return "寻物时联系方式为必填项"
    }

    let occurred = draft.occurredAt.trimmingCharacters(in: .whitespacesAndNewlines)
    if !occurred.isEmpty {
        if containsIllegalControl(occurred, allowNewline: false) || lostFoundRuneLength(occurred) > 40 {
            return "时间格式无效"
        }
    }

    if draft.images.count > lostFoundMaxImages {
        return "最多上传 \(lostFoundMaxImages) 张图片"
    }
    return nil
}

func lostFoundFormatRemainingDays(expiresAtSec: Int64, nowSec: Int64) -> String {
    let remaining = expiresAtSec - nowSec
    if remaining <= 0 { return "已过期" }
    let hours = (remaining + 3599) / 3600
    if hours >= 24 {
        let days = (remaining + 86399) / 86400
        return "剩 \(days) 天"
    }
    return "剩 \(hours) 小时"
}

private let lostFoundShortTimeLock = NSLock()
private let lostFoundShortTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    formatter.dateFormat = "MM-dd HH:mm"
    return formatter
}()

func lostFoundFormatShortTime(_ unixSec: Int64) -> String {
    guard unixSec > 0 else { return "" }
    let date = Date(timeIntervalSince1970: TimeInterval(unixSec))
    return lostFoundShortTimeLock.withLock {
        lostFoundShortTimeFormatter.string(from: date)
    }
}
