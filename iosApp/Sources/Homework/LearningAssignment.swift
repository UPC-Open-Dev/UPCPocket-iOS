import Foundation

enum LearningAssignmentPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case ketangpai
    case xuexitong
    case yuketang

    var id: Self { self }

    var label: String {
        switch self {
        case .ketangpai: "课堂派"
        case .xuexitong: "学习通"
        case .yuketang: "标准雨课堂"
        }
    }

    var homeURL: URL {
        switch self {
        case .ketangpai: URL(string: "https://www.ketangpai.com/")!
        case .xuexitong: URL(string: "https://i.chaoxing.com/base")!
        case .yuketang: URL(string: "https://www.yuketang.cn/web")!
        }
    }

    var allowedDomains: [String] {
        switch self {
        case .ketangpai: ["ketangpai.com"]
        case .xuexitong: ["chaoxing.com"]
        case .yuketang: ["yuketang.cn"]
        }
    }
}

struct LearningAssignment: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var platform: LearningAssignmentPlatform
    var title: String
    var course: String
    var dueAt: Date?
    var completed: Bool
    var sourceUrl: String?
    var createdAt: Date

    init(
        id: String = UUID().uuidString,
        platform: LearningAssignmentPlatform,
        title: String,
        course: String,
        dueAt: Date? = nil,
        completed: Bool = false,
        sourceUrl: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.platform = platform
        self.title = title
        self.course = course
        self.dueAt = dueAt
        self.completed = completed
        self.sourceUrl = sourceUrl
        self.createdAt = createdAt
    }

    var validatedSourceURL: URL? {
        guard let sourceUrl else { return nil }
        return validatedAssignmentURL(platform: platform, raw: sourceUrl)
    }

    var targetURL: URL {
        validatedSourceURL ?? platform.homeURL
    }

    var metaLabel: String {
        "\(platform.label) · \(course)"
    }

    func deadlineLabel(now: Date = .now) -> String? {
        guard let dueAt else { return nil }
        let day = CampusClock.day(dueAt)
        let time = CampusClock.clockLabel(dueAt)
        let prefix = (!completed && dueAt <= now) ? "已逾期 · " : "截止 "
        return "\(prefix)\(CampusClock.shortDate(day)) \(time)"
    }
}

func validatedAssignmentURL(platform: LearningAssignmentPlatform, raw: String) -> URL? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          trimmed.count <= 1024,
          let components = URLComponents(string: trimmed),
          components.scheme?.lowercased() == "https",
          components.user == nil,
          components.password == nil,
          components.port == nil || components.port == 443,
          let host = components.host?.lowercased(),
          !host.isEmpty else {
        return nil
    }
    let allowed = platform.allowedDomains.contains { domain in
        host == domain || host.hasSuffix(".\(domain)")
    }
    guard allowed, let url = components.url else { return nil }
    return url
}
