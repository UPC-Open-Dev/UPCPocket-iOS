import Foundation

let communityAuthDefaultBaseURL = "https://dining.upcpocket.cn"
let defaultAllowedCommunityEmailDomains = ["s.upc.edu.cn", "upc.edu.cn"]

enum CommunityAccountKind: String, Codable, Sendable, Equatable {
    case student = "STUDENT"
    case staff = "STAFF"
    case unknown = "UNKNOWN"

    var label: String {
        switch self {
        case .student: "学生邮箱"
        case .staff: "教职工邮箱"
        case .unknown: "待核验身份"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = CommunityAccountKind(rawValue: raw.uppercased()) ?? .unknown
    }
}

enum CommunityOTPPurpose: String, Codable, Sendable, Equatable {
    case register = "REGISTER"
    case resetPassword = "RESET_PASSWORD"
}

struct CommunityUser: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let nickname: String
    let status: String
    let accountKind: CommunityAccountKind
    let muteUntil: Int64?
    let createdAt: Int64

    init(
        id: String,
        nickname: String,
        status: String = "ACTIVE",
        accountKind: CommunityAccountKind = .unknown,
        muteUntil: Int64? = nil,
        createdAt: Int64 = 0
    ) {
        self.id = id
        self.nickname = nickname
        self.status = status
        self.accountKind = accountKind
        self.muteUntil = muteUntil
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, nickname, status, accountKind, muteUntil, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "ACTIVE"
        accountKind = try c.decodeIfPresent(CommunityAccountKind.self, forKey: .accountKind) ?? .unknown
        muteUntil = try c.decodeIfPresent(Int64.self, forKey: .muteUntil)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
    }
}

struct CommunityAuthResponse: Codable, Equatable, Sendable {
    let token: String
    let expiresAt: Int64
    let user: CommunityUser
}

struct CommunitySavedSession: Codable, Equatable, Sendable {
    let token: String
    let expiresAt: Int64
    let user: CommunityUser
}

struct CommunityAuthMeta: Codable, Equatable, Sendable {
    let serviceMode: String
    let powDifficulty: Int
    let allowedEmailDomains: [String]
    let smtpAvailable: Bool

    init(
        serviceMode: String = "NORMAL",
        powDifficulty: Int = 16,
        allowedEmailDomains: [String] = defaultAllowedCommunityEmailDomains,
        smtpAvailable: Bool = true
    ) {
        self.serviceMode = serviceMode
        self.powDifficulty = powDifficulty
        self.allowedEmailDomains = allowedEmailDomains
        self.smtpAvailable = smtpAvailable
    }

    private enum CodingKeys: String, CodingKey {
        case serviceMode, powDifficulty, allowedEmailDomains, smtpAvailable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serviceMode = try c.decodeIfPresent(String.self, forKey: .serviceMode) ?? "NORMAL"
        powDifficulty = try c.decodeIfPresent(Int.self, forKey: .powDifficulty) ?? 16
        allowedEmailDomains = try c.decodeIfPresent([String].self, forKey: .allowedEmailDomains)
            ?? defaultAllowedCommunityEmailDomains
        smtpAvailable = try c.decodeIfPresent(Bool.self, forKey: .smtpAvailable) ?? true
    }
}

struct CommunityChallenge: Codable, Equatable, Sendable {
    let challengeId: String
    let nonce: String
    let difficulty: Int
    let issuedAt: Int64
    let expiresAt: Int64
    let signature: String
    let token: String

    init(
        challengeId: String = "",
        nonce: String = "",
        difficulty: Int = 16,
        issuedAt: Int64 = 0,
        expiresAt: Int64 = 0,
        signature: String = "",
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

    private enum CodingKeys: String, CodingKey {
        case challengeId, nonce, difficulty, issuedAt, expiresAt, signature, token
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        challengeId = try c.decodeIfPresent(String.self, forKey: .challengeId) ?? ""
        nonce = try c.decodeIfPresent(String.self, forKey: .nonce) ?? ""
        difficulty = try c.decodeIfPresent(Int.self, forKey: .difficulty) ?? 16
        issuedAt = try c.decodeIfPresent(Int64.self, forKey: .issuedAt) ?? 0
        expiresAt = try c.decodeIfPresent(Int64.self, forKey: .expiresAt) ?? 0
        signature = try c.decodeIfPresent(String.self, forKey: .signature) ?? ""
        token = try c.decode(String.self, forKey: .token)
    }
}

struct CommunityAuthError: Error, Equatable, Sendable {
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

enum CommunityAuthResult<T: Sendable>: Sendable {
    case success(T)
    case failure(CommunityAuthError)
}

func validateCommunityEmail(
    _ raw: String,
    allowedDomains: [String] = defaultAllowedCommunityEmailDomains
) -> String? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s.isEmpty || s.count > 120 { return "请输入校园邮箱地址" }
    guard let at = s.firstIndex(of: "@"),
          at != s.startIndex,
          at == s.lastIndex(of: "@"),
          s.index(after: at) < s.endIndex
    else {
        return "邮箱格式不正确"
    }
    let local = String(s[..<at])
    let domain = String(s[s.index(after: at)...])
    if local.count > 64 || local.hasPrefix(".") || local.hasSuffix(".") || local.contains("..") {
        return "邮箱格式不正确"
    }
    if local.contains("+") { return "不支持带 + 号的邮箱别名" }
    let allowedLocal = local.unicodeScalars.allSatisfy { scalar in
        (scalar >= "a" && scalar <= "z") ||
            (scalar >= "0" && scalar <= "9") ||
            scalar == "." || scalar == "_" || scalar == "-"
    }
    if !allowedLocal { return "邮箱格式不正确" }
    let normalizedAllowed = allowedDomains.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    if !normalizedAllowed.contains(domain) {
        return "仅支持 @s.upc.edu.cn 或 @upc.edu.cn 校园邮箱"
    }
    return nil
}

func validateCommunityOtpCode(_ raw: String) -> String? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard s.count == 6, s.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
        return "请输入 6 位数字验证码"
    }
    return nil
}

func validateCommunityNickname(_ raw: String) -> String? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let len = s.unicodeScalars.count
    let hasControl = s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    guard (2...16).contains(len), !hasControl else {
        return "昵称长度需为 2–16 个字符"
    }
    return nil
}

func validateCommunityPassword(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let bytes = raw.utf8.count
    guard !trimmed.isEmpty, (8...72).contains(bytes) else {
        return "密码长度需为 8–72 位"
    }
    return nil
}

func communityAuthErrorMessage(code: String, fallback: String = "") -> String {
    let cleanFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    switch code {
    case "INVALID_REQUEST": return "请求格式不正确"
    case "VALIDATION_FAILED": return cleanFallback.isEmpty ? "输入内容不符合要求" : cleanFallback
    case "EMAIL_DOMAIN_NOT_ALLOWED": return "仅支持中国石油大学校园邮箱（@s.upc.edu.cn / @upc.edu.cn）"
    case "EMAIL_ALREADY_REGISTERED": return "该邮箱已注册，请直接登录或找回密码"
    case "OTP_INVALID", "INVALID_OTP": return "验证码不正确"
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
    case "SERVICE_READ_ONLY": return "服务当前处于只读维护状态"
    case "DOWNSTREAM_UNAVAILABLE": return "关联评价服务暂时不可用，请稍后重试注销"
    case "NETWORK_ERROR": return "网络连接失败，请稍后重试"
    default: return cleanFallback.isEmpty ? "网络或服务暂时不可用，请稍后重试" : cleanFallback
    }
}
