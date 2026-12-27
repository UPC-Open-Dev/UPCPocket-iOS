import Foundation

enum GuideTarget: Equatable, Hashable, Sendable {
    case tab(CampusDestination)
    case settings
    case homeSettings
    case appearance
    case widgets
    case about
    case userGuide
    case schoolAccount
    case curriculum
    case academicCalendar
    case floorPlan
    case campusMap
    case classrooms
    case library
    case directory
    case grades
    case eStation
    case jwxtExams
    case shiguang
    case cardBalance
    case lostFound
    case dining
    case courseEval
    case powerTangdaowan
    case learningPlatforms
}

struct GuideAction: Equatable, Sendable {
    let label: String
    let target: GuideTarget
}

struct OnboardingPoint: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
}

struct ReleaseHighlight: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let summary: String
    let icon: String
    let action: GuideAction?

    init(id: String, title: String, summary: String, icon: String, action: GuideAction? = nil) {
        self.id = id
        self.title = title
        self.summary = summary
        self.icon = icon
        self.action = action
    }
}

struct ReleaseGuide: Identifiable, Equatable, Sendable {
    let releaseId: String
    let versionLabel: String
    let headline: String
    let subtitle: String
    let highlights: [ReleaseHighlight]

    var id: String { releaseId }
}

struct GuideEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let summary: String
    let steps: [String]
    let note: String?
    let keywords: String
    let action: GuideAction?

    init(
        id: String,
        title: String,
        summary: String,
        steps: [String],
        note: String? = nil,
        keywords: String = "",
        action: GuideAction? = nil
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.steps = steps
        self.note = note
        self.keywords = keywords
        self.action = action
    }
}

struct GuideCategory: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let entries: [GuideEntry]
}

enum GuideFilter {
    static func filterCategories(
        _ categories: [GuideCategory],
        selectedCategoryID: String?,
        query: String
    ) -> [GuideCategory] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped: [GuideCategory]
        if let selectedCategoryID, !selectedCategoryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scoped = categories.filter { $0.id == selectedCategoryID }
        } else {
            scoped = categories
        }
        guard !term.isEmpty else { return scoped }

        return scoped.compactMap { category in
            let categoryMatches = category.title.localizedCaseInsensitiveContains(term)
                || category.subtitle.localizedCaseInsensitiveContains(term)
            let matchedEntries: [GuideEntry]
            if categoryMatches {
                matchedEntries = category.entries
            } else {
                matchedEntries = category.entries.filter { entry in
                    entry.title.localizedCaseInsensitiveContains(term)
                        || entry.summary.localizedCaseInsensitiveContains(term)
                        || entry.keywords.localizedCaseInsensitiveContains(term)
                        || (entry.note?.localizedCaseInsensitiveContains(term) ?? false)
                        || entry.steps.contains { $0.localizedCaseInsensitiveContains(term) }
                }
            }
            guard !matchedEntries.isEmpty else { return nil }
            return GuideCategory(
                id: category.id,
                title: category.title,
                subtitle: category.subtitle,
                icon: category.icon,
                entries: matchedEntries
            )
        }
    }
}
