import Foundation

let courseEvalDefaultBaseURL = "https://eval.upcpocket.cn"
let courseEvalRatingVersion = 2

struct EvalCollege: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let name: String
    let aliases: [String]
    let campus: String?

    init(id: String, code: String = "", name: String, aliases: [String] = [], campus: String? = nil) {
        self.id = id
        self.code = code
        self.name = name
        self.aliases = aliases
        self.campus = campus
    }

    private enum CodingKeys: String, CodingKey { case id, code, name, aliases, campus }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        campus = try c.decodeIfPresent(String.self, forKey: .campus)
    }
}

struct EvalTerm: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let yearTerm: String
    let isCurrent: Bool

    private enum CodingKeys: String, CodingKey { case id, code, yearTerm, isCurrent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        yearTerm = try c.decodeIfPresent(String.self, forKey: .yearTerm) ?? ""
        isCurrent = try c.decodeIfPresent(Bool.self, forKey: .isCurrent) ?? false
    }
}

struct SixDimensions: Codable, Equatable, Sendable {
    let attendanceStrictness: Double?
    let gradingLeniency: Double?
    let effortMatters: Double?
    let workloadDifficulty: Double?
    let approachability: Double?
    let teachingQuality: Double?

    init(
        attendanceStrictness: Double? = nil,
        gradingLeniency: Double? = nil,
        effortMatters: Double? = nil,
        workloadDifficulty: Double? = nil,
        approachability: Double? = nil,
        teachingQuality: Double? = nil
    ) {
        self.attendanceStrictness = attendanceStrictness
        self.gradingLeniency = gradingLeniency
        self.effortMatters = effortMatters
        self.workloadDifficulty = workloadDifficulty
        self.approachability = approachability
        self.teachingQuality = teachingQuality
    }

    var asList: [Double?] {
        [
            attendanceStrictness,
            gradingLeniency,
            effortMatters,
            workloadDifficulty,
            approachability,
            teachingQuality,
        ]
    }

    var allPresent: Bool {
        asList.allSatisfy { $0 != nil && $0!.isFinite }
    }

    func toTicks(fallback: Int = 45) -> SixDimensionsTicks {
        SixDimensionsTicks(
            attendance: Self.toTick(attendanceStrictness, fallback: fallback),
            grading: Self.toTick(gradingLeniency, fallback: fallback),
            effort: Self.toTick(effortMatters, fallback: fallback),
            workload: Self.toTick(workloadDifficulty, fallback: fallback),
            approachability: Self.toTick(approachability, fallback: fallback),
            teaching: Self.toTick(teachingQuality, fallback: fallback)
        )
    }

    private static func toTick(_ value: Double?, fallback: Int) -> Int {
        guard let value, value.isFinite else { return fallback }
        return min(50, max(40, Int((value * 10.0).rounded())))
    }
}

/// Exact integer representation of the 6 dimensions in tenths (40...50 => 4.0...5.0).
struct SixDimensionsTicks: Equatable, Sendable {
    var attendance: Int = 45
    var grading: Int = 45
    var effort: Int = 45
    var workload: Int = 45
    var approachability: Int = 45
    var teaching: Int = 45

    func toSixDimensions() -> SixDimensions {
        SixDimensions(
            attendanceStrictness: Double(min(50, max(40, attendance))) / 10.0,
            gradingLeniency: Double(min(50, max(40, grading))) / 10.0,
            effortMatters: Double(min(50, max(40, effort))) / 10.0,
            workloadDifficulty: Double(min(50, max(40, workload))) / 10.0,
            approachability: Double(min(50, max(40, approachability))) / 10.0,
            teachingQuality: Double(min(50, max(40, teaching))) / 10.0
        )
    }

    var isValid: Bool {
        (40...50).contains(attendance) &&
            (40...50).contains(grading) &&
            (40...50).contains(effort) &&
            (40...50).contains(workload) &&
            (40...50).contains(approachability) &&
            (40...50).contains(teaching)
    }
}

struct EvalDimensionSpec: Sendable {
    let shortLabel: String
    let title: String
    let lowHint: String
    let highHint: String
}

let courseEvalDimensionSpecs: [EvalDimensionSpec] = [
    EvalDimensionSpec(shortLabel: "考勤", title: "考勤宽严", lowHint: "点名严格", highHint: "相对宽松"),
    EvalDimensionSpec(shortLabel: "给分", title: "给分宽松度", lowHint: "给分偏严", highHint: "给分友好"),
    EvalDimensionSpec(shortLabel: "付出", title: "努力回报", lowHint: "较看基础", highHint: "付出有回报"),
    EvalDimensionSpec(shortLabel: "课业", title: "课业难度", lowHint: "任务较重", highHint: "轻松易跟"),
    EvalDimensionSpec(shortLabel: "亲和", title: "师生亲和", lowHint: "较严肃", highHint: "平易近人"),
    EvalDimensionSpec(shortLabel: "教学", title: "教学质量", lowHint: "中规中矩", highHint: "干货满满"),
]

enum EvalAssessmentMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case processOnly = "PROCESS_ONLY"
    case finalClosed = "FINAL_CLOSED"
    case finalOpen = "FINAL_OPEN"
    case finalSemiOpen = "FINAL_SEMI_OPEN"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .processOnly: "过程化考核"
        case .finalClosed: "期末闭卷"
        case .finalOpen: "期末开卷"
        case .finalSemiOpen: "期末半开卷"
        }
    }

    static func fromWire(_ raw: String) -> EvalAssessmentMode? {
        EvalAssessmentMode(rawValue: raw)
    }
}

struct EvalOffering: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let teacherId: String
    let courseId: String
    let courseCode: String?
    let courseName: String
    let termId: String
    let yearTerm: String
    let isCurrentTerm: Bool
    let reviewCount: Int
    let independentReviewerCount: Int
    let ratingPublic: Bool
    let overallScore: Double?
    let dimensions: SixDimensions
    let assessmentCounts: [String: Int]

    init(
        id: String,
        teacherId: String,
        courseId: String,
        courseCode: String? = nil,
        courseName: String,
        termId: String,
        yearTerm: String,
        isCurrentTerm: Bool = false,
        reviewCount: Int = 0,
        independentReviewerCount: Int = 0,
        ratingPublic: Bool = false,
        overallScore: Double? = nil,
        dimensions: SixDimensions = SixDimensions(),
        assessmentCounts: [String: Int] = [:]
    ) {
        self.id = id
        self.teacherId = teacherId
        self.courseId = courseId
        self.courseCode = courseCode
        self.courseName = courseName
        self.termId = termId
        self.yearTerm = yearTerm
        self.isCurrentTerm = isCurrentTerm
        self.reviewCount = reviewCount
        self.independentReviewerCount = independentReviewerCount
        self.ratingPublic = ratingPublic
        self.overallScore = overallScore
        self.dimensions = dimensions
        self.assessmentCounts = assessmentCounts
    }

    private enum CodingKeys: String, CodingKey {
        case id, teacherId, courseId, courseCode, courseName, termId, yearTerm, isCurrentTerm
        case reviewCount, independentReviewerCount, ratingPublic, overallScore, dimensions, assessmentCounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        teacherId = try c.decodeIfPresent(String.self, forKey: .teacherId) ?? ""
        courseId = try c.decodeIfPresent(String.self, forKey: .courseId) ?? ""
        courseCode = try c.decodeIfPresent(String.self, forKey: .courseCode)
        courseName = try c.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        termId = try c.decodeIfPresent(String.self, forKey: .termId) ?? ""
        yearTerm = try c.decodeIfPresent(String.self, forKey: .yearTerm) ?? ""
        isCurrentTerm = try c.decodeIfPresent(Bool.self, forKey: .isCurrentTerm) ?? false
        reviewCount = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        independentReviewerCount = try c.decodeIfPresent(Int.self, forKey: .independentReviewerCount) ?? 0
        ratingPublic = try c.decodeIfPresent(Bool.self, forKey: .ratingPublic) ?? false
        overallScore = try c.decodeIfPresent(Double.self, forKey: .overallScore)
        dimensions = try c.decodeIfPresent(SixDimensions.self, forKey: .dimensions) ?? SixDimensions()
        assessmentCounts = try c.decodeIfPresent([String: Int].self, forKey: .assessmentCounts) ?? [:]
    }
}

struct GroupedCourseOfferings: Equatable, Identifiable, Sendable {
    let groupKey: String
    let courseName: String
    let latestOffering: EvalOffering
    let offerings: [EvalOffering]
    let distinctCodes: [String]
    let aggregatedAssessmentCounts: [(mode: EvalAssessmentMode, count: Int)]
    let totalReviews: Int
    let maxIndependentReviewers: Int

    var id: String { groupKey }

    static func == (lhs: GroupedCourseOfferings, rhs: GroupedCourseOfferings) -> Bool {
        lhs.groupKey == rhs.groupKey &&
            lhs.offerings == rhs.offerings &&
            lhs.distinctCodes == rhs.distinctCodes &&
            lhs.totalReviews == rhs.totalReviews &&
            lhs.maxIndependentReviewers == rhs.maxIndependentReviewers &&
            lhs.aggregatedAssessmentCounts.count == rhs.aggregatedAssessmentCounts.count &&
            zip(lhs.aggregatedAssessmentCounts, rhs.aggregatedAssessmentCounts).allSatisfy { $0.mode == $1.mode && $0.count == $1.count }
    }
}

func normalizeCourseName(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "（", with: "(")
        .replacingOccurrences(of: "）", with: ")")
        .split(whereSeparator: \.isWhitespace)
        .joined(separator: " ")
        .lowercased()
}

/// Folds offerings sharing the same normalized course name across terms/codes into one card.
func groupOfferingsByCourse(_ offerings: [EvalOffering]) -> [GroupedCourseOfferings] {
    guard !offerings.isEmpty else { return [] }
    var order: [String] = []
    var grouped: [String: [EvalOffering]] = [:]
    for off in offerings {
        let normalized = normalizeCourseName(off.courseName)
        let key = normalized.isEmpty ? off.courseId : normalized
        if grouped[key] == nil { order.append(key) }
        grouped[key, default: []].append(off)
    }
    let result: [GroupedCourseOfferings] = order.compactMap { key in
        guard let list = grouped[key], !list.isEmpty else { return nil }
        let sorted = list.sorted { a, b in
            if a.isCurrentTerm != b.isCurrentTerm { return a.isCurrentTerm && !b.isCurrentTerm }
            if a.yearTerm != b.yearTerm { return a.yearTerm > b.yearTerm }
            return (a.courseCode ?? "") < (b.courseCode ?? "")
        }
        var counts: [EvalAssessmentMode: Int] = [:]
        for off in sorted {
            for (wire, cnt) in off.assessmentCounts where cnt > 0 {
                if let mode = EvalAssessmentMode.fromWire(wire) {
                    counts[mode, default: 0] += cnt
                }
            }
        }
        let sortedCounts = counts
            .map { (mode: $0.key, count: $0.value) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.mode.rawValue < b.mode.rawValue
            }
        var seenCodes: Set<String> = []
        var distinctCodes: [String] = []
        for off in sorted {
            let trimmed = (off.courseCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seenCodes.insert(trimmed).inserted {
                distinctCodes.append(trimmed)
            }
        }
        let latest = sorted[0]
        return GroupedCourseOfferings(
            groupKey: key,
            courseName: latest.courseName,
            latestOffering: latest,
            offerings: sorted,
            distinctCodes: distinctCodes,
            aggregatedAssessmentCounts: sortedCounts,
            totalReviews: sorted.reduce(0) { $0 + $1.reviewCount },
            maxIndependentReviewers: sorted.map(\.independentReviewerCount).max() ?? 0
        )
    }
    return result.sorted { a, b in
        if a.latestOffering.isCurrentTerm != b.latestOffering.isCurrentTerm {
            return a.latestOffering.isCurrentTerm && !b.latestOffering.isCurrentTerm
        }
        if a.latestOffering.yearTerm != b.latestOffering.yearTerm {
            return a.latestOffering.yearTerm > b.latestOffering.yearTerm
        }
        return a.courseName < b.courseName
    }
}

func formatAssessmentSummary(_ counts: [(mode: EvalAssessmentMode, count: Int)]) -> String {
    counts
        .filter { $0.count > 0 }
        .sorted { $0.count > $1.count }
        .map { "\($0.mode.label) \($0.count)" }
        .joined(separator: " · ")
}

struct EvalTeacher: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let sourceId: String?
    let name: String
    let title: String?
    let collegeId: String
    let collegeName: String
    let campus: String?
    let identityKind: String
    let tags: [String]
    let reviewCount: Int
    let independentReviewerCount: Int
    let ratingPublic: Bool
    let overallScore: Double?
    let dimensions: SixDimensions
    let ratingVersion: Int
    let offerings: [EvalOffering]
    let hasCurrentTerm: Bool

    private enum CodingKeys: String, CodingKey {
        case id, sourceId, name, title, collegeId, collegeName, campus, identityKind, tags
        case reviewCount, independentReviewerCount, ratingPublic, overallScore, dimensions
        case ratingVersion, offerings, hasCurrentTerm
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sourceId = try c.decodeIfPresent(String.self, forKey: .sourceId)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title)
        collegeId = try c.decodeIfPresent(String.self, forKey: .collegeId) ?? ""
        collegeName = try c.decodeIfPresent(String.self, forKey: .collegeName) ?? ""
        campus = try c.decodeIfPresent(String.self, forKey: .campus)
        identityKind = try c.decodeIfPresent(String.self, forKey: .identityKind) ?? "official_profile"
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        reviewCount = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        independentReviewerCount = try c.decodeIfPresent(Int.self, forKey: .independentReviewerCount) ?? 0
        ratingPublic = try c.decodeIfPresent(Bool.self, forKey: .ratingPublic) ?? false
        overallScore = try c.decodeIfPresent(Double.self, forKey: .overallScore)
        dimensions = try c.decodeIfPresent(SixDimensions.self, forKey: .dimensions) ?? SixDimensions()
        ratingVersion = try c.decodeIfPresent(Int.self, forKey: .ratingVersion) ?? courseEvalRatingVersion
        offerings = try c.decodeIfPresent([EvalOffering].self, forKey: .offerings) ?? []
        hasCurrentTerm = try c.decodeIfPresent(Bool.self, forKey: .hasCurrentTerm) ?? false
    }
}

struct EvalChallenge: Codable, Equatable, Sendable {
    let challengeId: String
    let nonce: String
    let difficulty: Int
    let issuedAt: Int64
    let expiresAt: Int64
    let signature: String
    let token: String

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
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
    }
}

struct CourseEvalMeta: Codable, Equatable, Sendable {
    let serviceMode: String
    let ratingVersion: Int
    let minIndependentReviews: Int
    let commentsEnabled: Bool
    let publicCommentsVisible: Bool
    let autoApproveScoreOnly: Bool
    let powRequired: Bool
    let powDifficulty: Int
    let commentMaxLength: Int
    let colleges: [EvalCollege]
    let terms: [EvalTerm]
    let catalogVersion: Int64

    init(
        serviceMode: String = "NORMAL",
        ratingVersion: Int = courseEvalRatingVersion,
        minIndependentReviews: Int = 5,
        commentsEnabled: Bool = false,
        publicCommentsVisible: Bool = false,
        autoApproveScoreOnly: Bool = true,
        powRequired: Bool = false,
        powDifficulty: Int = 16,
        commentMaxLength: Int = 300,
        colleges: [EvalCollege] = [],
        terms: [EvalTerm] = [],
        catalogVersion: Int64 = 0
    ) {
        self.serviceMode = serviceMode
        self.ratingVersion = ratingVersion
        self.minIndependentReviews = minIndependentReviews
        self.commentsEnabled = commentsEnabled
        self.publicCommentsVisible = publicCommentsVisible
        self.autoApproveScoreOnly = autoApproveScoreOnly
        self.powRequired = powRequired
        self.powDifficulty = powDifficulty
        self.commentMaxLength = commentMaxLength
        self.colleges = colleges
        self.terms = terms
        self.catalogVersion = catalogVersion
    }

    private enum CodingKeys: String, CodingKey {
        case serviceMode, ratingVersion, minIndependentReviews, commentsEnabled
        case publicCommentsVisible, autoApproveScoreOnly, powRequired, powDifficulty
        case commentMaxLength, colleges, terms, catalogVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serviceMode = try c.decodeIfPresent(String.self, forKey: .serviceMode) ?? "NORMAL"
        ratingVersion = try c.decodeIfPresent(Int.self, forKey: .ratingVersion) ?? courseEvalRatingVersion
        minIndependentReviews = try c.decodeIfPresent(Int.self, forKey: .minIndependentReviews) ?? 5
        commentsEnabled = try c.decodeIfPresent(Bool.self, forKey: .commentsEnabled) ?? false
        publicCommentsVisible = try c.decodeIfPresent(Bool.self, forKey: .publicCommentsVisible) ?? false
        autoApproveScoreOnly = try c.decodeIfPresent(Bool.self, forKey: .autoApproveScoreOnly) ?? true
        powRequired = try c.decodeIfPresent(Bool.self, forKey: .powRequired) ?? false
        powDifficulty = try c.decodeIfPresent(Int.self, forKey: .powDifficulty) ?? 16
        commentMaxLength = try c.decodeIfPresent(Int.self, forKey: .commentMaxLength) ?? 300
        colleges = try c.decodeIfPresent([EvalCollege].self, forKey: .colleges) ?? []
        terms = try c.decodeIfPresent([EvalTerm].self, forKey: .terms) ?? []
        catalogVersion = try c.decodeIfPresent(Int64.self, forKey: .catalogVersion) ?? 0
    }
}

struct TeacherPageResponse: Codable, Equatable, Sendable {
    let items: [EvalTeacher]
    let total: Int

    private enum CodingKeys: String, CodingKey { case items, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([EvalTeacher].self, forKey: .items) ?? []
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

struct PublicEvalReview: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let teacherId: String
    let courseId: String
    let courseName: String
    let termId: String
    let yearTerm: String
    let dimensions: SixDimensions
    let assessmentMode: EvalAssessmentMode?
    let comment: String?
    let authorNickname: String
    let createdWeek: String
    let likeCount: Int
    let likedByMe: Bool
    let ratingVersion: Int
    let isHistoricalMigrated: Bool

    private enum CodingKeys: String, CodingKey {
        case id, teacherId, courseId, courseName, termId, yearTerm, dimensions, assessmentMode
        case comment, authorNickname, createdWeek, likeCount, likedByMe, ratingVersion, isHistoricalMigrated
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        teacherId = try c.decodeIfPresent(String.self, forKey: .teacherId) ?? ""
        courseId = try c.decodeIfPresent(String.self, forKey: .courseId) ?? ""
        courseName = try c.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        termId = try c.decodeIfPresent(String.self, forKey: .termId) ?? ""
        yearTerm = try c.decodeIfPresent(String.self, forKey: .yearTerm) ?? ""
        dimensions = try c.decodeIfPresent(SixDimensions.self, forKey: .dimensions) ?? SixDimensions()
        assessmentMode = try c.decodeIfPresent(EvalAssessmentMode.self, forKey: .assessmentMode)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        authorNickname = try c.decodeIfPresent(String.self, forKey: .authorNickname) ?? "匿名石大学子"
        createdWeek = try c.decodeIfPresent(String.self, forKey: .createdWeek) ?? ""
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount) ?? 0
        likedByMe = try c.decodeIfPresent(Bool.self, forKey: .likedByMe) ?? false
        ratingVersion = try c.decodeIfPresent(Int.self, forKey: .ratingVersion) ?? courseEvalRatingVersion
        isHistoricalMigrated = try c.decodeIfPresent(Bool.self, forKey: .isHistoricalMigrated) ?? false
    }

    func withLike(liked: Bool, likeCount: Int) -> PublicEvalReview {
        PublicEvalReview(
            id: id,
            teacherId: teacherId,
            courseId: courseId,
            courseName: courseName,
            termId: termId,
            yearTerm: yearTerm,
            dimensions: dimensions,
            assessmentMode: assessmentMode,
            comment: comment,
            authorNickname: authorNickname,
            createdWeek: createdWeek,
            likeCount: likeCount,
            likedByMe: liked,
            ratingVersion: ratingVersion,
            isHistoricalMigrated: isHistoricalMigrated
        )
    }

    private init(
        id: String, teacherId: String, courseId: String, courseName: String,
        termId: String, yearTerm: String, dimensions: SixDimensions, assessmentMode: EvalAssessmentMode?,
        comment: String?, authorNickname: String, createdWeek: String, likeCount: Int,
        likedByMe: Bool, ratingVersion: Int, isHistoricalMigrated: Bool
    ) {
        self.id = id
        self.teacherId = teacherId
        self.courseId = courseId
        self.courseName = courseName
        self.termId = termId
        self.yearTerm = yearTerm
        self.dimensions = dimensions
        self.assessmentMode = assessmentMode
        self.comment = comment
        self.authorNickname = authorNickname
        self.createdWeek = createdWeek
        self.likeCount = likeCount
        self.likedByMe = likedByMe
        self.ratingVersion = ratingVersion
        self.isHistoricalMigrated = isHistoricalMigrated
    }
}

struct PublicReviewPageResponse: Codable, Equatable, Sendable {
    let items: [PublicEvalReview]
    let total: Int

    private enum CodingKeys: String, CodingKey { case items, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([PublicEvalReview].self, forKey: .items) ?? []
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

struct OwnerEvalReview: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let teacherId: String
    let teacherName: String
    let courseId: String
    let courseName: String
    let termId: String
    let yearTerm: String
    let dimensions: SixDimensions
    let assessmentMode: EvalAssessmentMode?
    let comment: String?
    let status: String
    let rejectReason: String
    let riskFlags: [String]
    let riskReason: String
    let likeCount: Int
    let reportCount: Int
    let ratingVersion: Int
    let createdAt: Int64
    let updatedAt: Int64
    let reviewedAt: Int64?
    let reviewedBy: String

    private enum CodingKeys: String, CodingKey {
        case id, teacherId, teacherName, courseId, courseName, termId, yearTerm, dimensions
        case assessmentMode, comment, status, rejectReason, riskFlags, riskReason
        case likeCount, reportCount, ratingVersion, createdAt, updatedAt, reviewedAt, reviewedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        teacherId = try c.decodeIfPresent(String.self, forKey: .teacherId) ?? ""
        teacherName = try c.decodeIfPresent(String.self, forKey: .teacherName) ?? ""
        courseId = try c.decodeIfPresent(String.self, forKey: .courseId) ?? ""
        courseName = try c.decodeIfPresent(String.self, forKey: .courseName) ?? ""
        termId = try c.decodeIfPresent(String.self, forKey: .termId) ?? ""
        yearTerm = try c.decodeIfPresent(String.self, forKey: .yearTerm) ?? ""
        dimensions = try c.decodeIfPresent(SixDimensions.self, forKey: .dimensions) ?? SixDimensions()
        assessmentMode = try c.decodeIfPresent(EvalAssessmentMode.self, forKey: .assessmentMode)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "PENDING_REVIEW"
        rejectReason = try c.decodeIfPresent(String.self, forKey: .rejectReason) ?? ""
        riskFlags = try c.decodeIfPresent([String].self, forKey: .riskFlags) ?? []
        riskReason = try c.decodeIfPresent(String.self, forKey: .riskReason) ?? ""
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount) ?? 0
        reportCount = try c.decodeIfPresent(Int.self, forKey: .reportCount) ?? 0
        ratingVersion = try c.decodeIfPresent(Int.self, forKey: .ratingVersion) ?? courseEvalRatingVersion
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        reviewedAt = try c.decodeIfPresent(Int64.self, forKey: .reviewedAt)
        reviewedBy = try c.decodeIfPresent(String.self, forKey: .reviewedBy) ?? ""
    }

    func withStatus(_ status: String) -> OwnerEvalReview {
        OwnerEvalReview(
            id: id, teacherId: teacherId, teacherName: teacherName, courseId: courseId,
            courseName: courseName, termId: termId, yearTerm: yearTerm, dimensions: dimensions,
            assessmentMode: assessmentMode, comment: comment, status: status, rejectReason: rejectReason,
            riskFlags: riskFlags, riskReason: riskReason, likeCount: likeCount, reportCount: reportCount,
            ratingVersion: ratingVersion, createdAt: createdAt, updatedAt: updatedAt,
            reviewedAt: reviewedAt, reviewedBy: reviewedBy
        )
    }

    private init(
        id: String, teacherId: String, teacherName: String, courseId: String,
        courseName: String, termId: String, yearTerm: String, dimensions: SixDimensions,
        assessmentMode: EvalAssessmentMode?, comment: String?, status: String, rejectReason: String,
        riskFlags: [String], riskReason: String, likeCount: Int, reportCount: Int,
        ratingVersion: Int, createdAt: Int64, updatedAt: Int64, reviewedAt: Int64?, reviewedBy: String
    ) {
        self.id = id
        self.teacherId = teacherId
        self.teacherName = teacherName
        self.courseId = courseId
        self.courseName = courseName
        self.termId = termId
        self.yearTerm = yearTerm
        self.dimensions = dimensions
        self.assessmentMode = assessmentMode
        self.comment = comment
        self.status = status
        self.rejectReason = rejectReason
        self.riskFlags = riskFlags
        self.riskReason = riskReason
        self.likeCount = likeCount
        self.reportCount = reportCount
        self.ratingVersion = ratingVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.reviewedAt = reviewedAt
        self.reviewedBy = reviewedBy
    }
}

struct OwnerReviewPageResponse: Codable, Equatable, Sendable {
    let items: [OwnerEvalReview]
    let total: Int

    private enum CodingKeys: String, CodingKey { case items, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([OwnerEvalReview].self, forKey: .items) ?? []
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

struct ReviewWriteResponse: Codable, Equatable, Sendable {
    let review: OwnerEvalReview
    let message: String

    private enum CodingKeys: String, CodingKey { case review, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        review = try c.decode(OwnerEvalReview.self, forKey: .review)
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

struct ReviewLikeResponse: Codable, Equatable, Sendable {
    let liked: Bool
    let likeCount: Int
}

struct ReviewReportResponse: Codable, Equatable, Sendable {
    let accepted: Bool
    let folded: Bool
    let reportCount: Int

    private enum CodingKeys: String, CodingKey { case accepted, folded, reportCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? true
        folded = try c.decodeIfPresent(Bool.self, forKey: .folded) ?? false
        reportCount = try c.decodeIfPresent(Int.self, forKey: .reportCount) ?? 0
    }
}

enum EvalReportReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case spam = "SPAM"
    case inappropriate = "INAPPROPRIATE"
    case falseInfo = "FALSE_INFO"
    case privacy = "PRIVACY"
    case other = "OTHER"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spam: "垃圾广告"
        case .inappropriate: "不当言论"
        case .falseInfo: "失实信息"
        case .privacy: "泄露隐私"
        case .other: "其他问题"
        }
    }
}

enum GovernanceRequestType: String, CaseIterable, Codable, Identifiable, Sendable {
    case teacherProfileCorrection = "teacher_profile_correction"
    case courseOfferingCorrection = "course_offering_correction"
    case reviewReport = "review_report"
    case reviewWithdrawal = "review_withdrawal"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .teacherProfileCorrection: "教师资料纠错"
        case .courseOfferingCorrection: "课程与开课纠错"
        case .reviewReport: "评价申诉/举报"
        case .reviewWithdrawal: "评价撤回协助"
        }
    }
}

struct GovernanceRequestRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let requestType: GovernanceRequestType
    let requesterKind: String
    let targetTeacherId: String?
    let targetCourseId: String?
    let targetOfferingId: String?
    let targetReviewId: String?
    let statement: String
    let evidenceSummary: String
    let status: String
    let resolution: String
    let createdAt: Int64
    let updatedAt: Int64
    let resolvedAt: Int64?

    private enum CodingKeys: String, CodingKey {
        case id, requestType, requesterKind, targetTeacherId, targetCourseId, targetOfferingId
        case targetReviewId, statement, evidenceSummary, status, resolution, createdAt, updatedAt, resolvedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        requestType = try c.decode(GovernanceRequestType.self, forKey: .requestType)
        requesterKind = try c.decodeIfPresent(String.self, forKey: .requesterKind) ?? ""
        targetTeacherId = try c.decodeIfPresent(String.self, forKey: .targetTeacherId)
        targetCourseId = try c.decodeIfPresent(String.self, forKey: .targetCourseId)
        targetOfferingId = try c.decodeIfPresent(String.self, forKey: .targetOfferingId)
        targetReviewId = try c.decodeIfPresent(String.self, forKey: .targetReviewId)
        statement = try c.decodeIfPresent(String.self, forKey: .statement) ?? ""
        evidenceSummary = try c.decodeIfPresent(String.self, forKey: .evidenceSummary) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "submitted"
        resolution = try c.decodeIfPresent(String.self, forKey: .resolution) ?? ""
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        resolvedAt = try c.decodeIfPresent(Int64.self, forKey: .resolvedAt)
    }

    func withStatus(_ status: String) -> GovernanceRequestRecord {
        GovernanceRequestRecord(
            id: id, requestType: requestType, requesterKind: requesterKind,
            targetTeacherId: targetTeacherId, targetCourseId: targetCourseId,
            targetOfferingId: targetOfferingId, targetReviewId: targetReviewId,
            statement: statement, evidenceSummary: evidenceSummary, status: status,
            resolution: resolution, createdAt: createdAt, updatedAt: updatedAt, resolvedAt: resolvedAt
        )
    }

    private init(
        id: String, requestType: GovernanceRequestType, requesterKind: String,
        targetTeacherId: String?, targetCourseId: String?, targetOfferingId: String?,
        targetReviewId: String?, statement: String, evidenceSummary: String,
        status: String, resolution: String, createdAt: Int64, updatedAt: Int64, resolvedAt: Int64?
    ) {
        self.id = id
        self.requestType = requestType
        self.requesterKind = requesterKind
        self.targetTeacherId = targetTeacherId
        self.targetCourseId = targetCourseId
        self.targetOfferingId = targetOfferingId
        self.targetReviewId = targetReviewId
        self.statement = statement
        self.evidenceSummary = evidenceSummary
        self.status = status
        self.resolution = resolution
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
    }
}

struct GovernanceListResponse: Codable, Equatable, Sendable {
    let items: [GovernanceRequestRecord]

    private enum CodingKeys: String, CodingKey { case items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([GovernanceRequestRecord].self, forKey: .items) ?? []
    }
}

struct CourseEvalError: Error, Equatable, Sendable {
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

enum CourseEvalResult<T: Sendable>: Sendable {
    case success(T)
    case failure(CourseEvalError)
}

enum CourseEvalMetaResult: Sendable {
    case updated(meta: CourseEvalMeta, etag: String)
    case notModified
    case failure(CourseEvalError)
}

func formatEvalScore(_ score: Double) -> String {
    String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), score)
}

func formatTickScore(_ tick: Int) -> String {
    String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(tick) / 10.0)
}

func evalIdentityKindLabel(_ identityKind: String) -> String {
    identityKind == "timetable_unit_name" ? "课表归档" : "官方师资"
}

func evalReviewStatusLabel(_ status: String) -> String {
    switch status {
    case "PENDING_REVIEW": "待审核"
    case "APPROVED": "已公开"
    case "REJECTED": "已驳回"
    case "WITHDRAWN": "已撤回"
    case "FOLDED_BY_REPORTS": "已折叠"
    case "REMOVED": "已移除"
    default: status
    }
}

func evalGovernanceStatusLabel(_ status: String) -> String {
    switch status {
    case "submitted": "已提交"
    case "triaged": "已分派"
    case "in_review": "核实中"
    case "accepted": "已采纳"
    case "rejected": "未采纳"
    case "withdrawn": "已撤回"
    case "completed": "已完成"
    default: status
    }
}

func courseEvalErrorMessage(code: String, fallback: String = "") -> String {
    let clean = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    switch code {
    case "INVALID_REQUEST": return clean.isEmpty ? "请求格式不正确" : clean
    case "VALIDATION_FAILED": return clean.isEmpty ? "评分须在 4.0 到 5.0 之间且最多一位小数" : clean
    case "AUTH_REQUIRED": return "请先登录校园评价账号"
    case "USER_MUTED": return "账号禁言中，暂不可提交或点赞"
    case "USER_BANNED": return "账号已被封禁"
    case "STUDENT_ACCOUNT_REQUIRED": return "提交课程评价须使用学生邮箱（@s.upc.edu.cn）；教职工邮箱仅支持浏览与提交资料纠错。"
    case "ACCOUNT_KIND_REVERIFY_REQUIRED": return "账号身份待核验，请先退出并重新登录一次校园邮箱账号。"
    case "RATING_VERSION_MISMATCH": return "评分规则已更新，请升级或刷新页面后重试。"
    case "COMMENTS_DISABLED": return "文字评论当前未开放，请仅提交六维评分。"
    case "CONTENT_BLOCKED": return "内容包含不支持的词汇，请修改后再提交。"
    case "DUPLICATE_OFFERING_REVIEW": return "你已提交过该课程与学期的有效评价，请在「我的评价」中查看。"
    case "RATE_LIMITED": return "操作过于频繁，请稍后再试。"
    case "SOURCE_BANNED": return "当前网络已被临时限制访问。"
    case "SERVICE_READ_ONLY": return "服务当前处于只读维护状态。"
    case "TEACHER_NOT_FOUND": return "未找到对应教师。"
    case "OFFERING_NOT_FOUND": return "未找到对应的教师开课关系。"
    case "REVIEW_NOT_FOUND": return "未找到对应评价。"
    case "GOVERNANCE_NOT_FOUND": return "未找到对应纠错工单。"
    case "FORBIDDEN": return "无权执行此操作。"
    case "ALREADY_REPORTED": return "你已举报过该条评价。"
    case "POW_INVALID": return "安全验证未通过，请重试。"
    case "POW_EXPIRED": return "安全验证已过期，请重试。"
    case "AUTH_SERVICE_UNAVAILABLE": return "统一认证服务暂时不可达，请稍后再试。"
    case "NETWORK_ERROR": return "网络连接失败，请稍后重试。"
    default: return clean.isEmpty ? "服务暂时不可用，请稍后重试。" : clean
    }
}
