import Foundation
import UPCPocketKit

enum CurriculumGradeOutcome: Equatable {
    case passed
    case notPassed
    case review
}

struct CurriculumGrade: Identifiable, Equatable {
    let id: String
    let code: String?
    let name: String
    let credits: Decimal?
    let nature: String?
    let outcome: CurriculumGradeOutcome

    init(
        id: String = UUID().uuidString,
        code: String? = nil,
        name: String,
        credits: Decimal? = nil,
        nature: String? = nil,
        outcome: CurriculumGradeOutcome
    ) {
        self.id = id
        self.code = code
        self.name = name
        self.credits = credits
        self.nature = nature
        self.outcome = outcome
    }
}

struct CurriculumCreditProgressLine: Identifiable, Equatable {
    var id: String { key.isEmpty ? name : key }
    let key: String
    let name: String
    let earned: Decimal
    let required: Decimal?
    let remaining: Decimal?

    init(
        key: String = "",
        name: String,
        earned: Decimal,
        required: Decimal?,
        remaining: Decimal?
    ) {
        self.key = key
        self.name = name
        self.earned = earned
        self.required = required
        self.remaining = remaining
    }
}

struct CurriculumManualAssignment: Identifiable, Equatable {
    var id: String { courseKey }
    let courseKey: String
    let name: String
    let credits: Decimal
    let categoryKey: String
    let categoryName: String
}

struct CurriculumCreditProgress: Equatable {
    let categories: [CurriculumCreditProgressLine]
    let review: [CurriculumGrade]
    let manualAssignments: [CurriculumManualAssignment]

    init(
        categories: [CurriculumCreditProgressLine],
        review: [CurriculumGrade],
        manualAssignments: [CurriculumManualAssignment] = []
    ) {
        self.categories = categories
        self.review = review
        self.manualAssignments = manualAssignments
    }
}

func curriculumManualCourseKey(for grade: CurriculumGrade) -> String {
    let code = ProgressMatcher.key(grade.code)
    if !code.isEmpty { return "c:\(code)" }
    let name = ProgressMatcher.key(grade.name)
    if !name.isEmpty { return "n:\(name)" }
    return "id:\(grade.id)"
}

enum CurriculumCreditFormat {
    private static let decimalPattern = try! NSRegularExpression(pattern: "^[0-9]+(?:\\.[0-9]+)?$")
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func parseDecimal(_ raw: String?) -> Decimal? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let range = NSRange(location: 0, length: trimmed.utf16.count)
        guard decimalPattern.firstMatch(in: trimmed, range: range) != nil else { return nil }
        return Decimal(string: trimmed, locale: posixLocale)
    }

    static func format(_ value: Decimal) -> String {
        var copy = value
        NSDecimalCompact(&copy)
        return NSDecimalString(&copy, posixLocale)
    }

    static func formatValueOrPending(_ raw: String?, unit: String = "学分") -> String {
        guard let decimal = parseDecimal(raw) else { return "待核对" }
        return "\(format(decimal)) \(unit)"
    }
}

private enum ProgressMatcher {
    static let whitespace = try! NSRegularExpression(pattern: "\\s+")
    static let direction = try! NSRegularExpression(pattern: "方向\\s*[:：]\\s*([^，,；;。·]+)")
    static let directionMarker = try! NSRegularExpression(pattern: "方向\\s*[:：]")
    static let totalRule = try! NSRegularExpression(
        pattern: "^(?:至少修读|要求从本专业选修课程中至少取得)([0-9]+(?:\\.[0-9]+)?)学分(?:通识教育选修课程)?(?:[，,。；;]|$)"
    )

    static let nonDirectionKeys: Set<String> = Set([
        "公共课程", "公共课", "公共平台课程", "通识教育课程", "通识教育", "通识课程",
        "学科基础课程", "学科基础", "专业基础类", "数理基础类", "大类基础课程", "大类平台课程",
        "专业课程", "专业课", "专业选修", "专业选修课程", "专业选修课", "专业必修", "专业必修课程",
        "本科课程", "研究生课程", "不分方向", "(不分方向)", "跨方向类", "跨学科课程", "主方向",
    ].map { $0.lowercased() })

    static let generalElectiveNatureKeys: Set<String> = [
        "通识选修", "通识选修课", "通识选修课程", "公选", "公选课", "公共选修", "公共选修课", "公共选修课程",
    ]

    static let explicitRequiredNatureKeys: Set<String> = [
        "必修", "必修课", "必修课程", "公共必修", "公共必修课", "通识必修", "通识必修课",
        "专业必修", "专业必修课", "专业基础", "专业基础课", "大类基础", "学科基础",
    ]

    static let allowedNormalCategories: Set<String> = [
        "general_required", "general_elective", "foundation", "major_required",
        "major_elective", "interdisciplinary", "research_training",
    ]

    static let allowedCombinedCategories: Set<String> = allowedNormalCategories.union(["practice", "other"])
    static let requiredCategories: Set<String> = ["general_required", "foundation", "major_required", "under_required"]

    static func key(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        let normalized = value.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let range = NSRange(location: 0, length: normalized.utf16.count)
        return whitespace.stringByReplacingMatches(in: normalized, range: range, withTemplate: "")
    }

    static func moduleKey(_ name: String) -> String? {
        if name.contains("第二课堂") { return nil }
        if name == "必修课程" || name.contains("本科阶段必修") { return "under_required" }
        if name == "选修课程" || name.contains("本科阶段选修") { return "under_elective" }
        if name.contains("通识必修") { return "general_required" }
        if name.contains("通识选修") { return "general_elective" }
        if name.contains("大类基础") || name.contains("学科基础") || name.contains("专业基础") { return "foundation" }
        if name.contains("专业必修") { return "major_required" }
        if name.contains("专业选修") { return "major_elective" }
        if name.contains("科研训练") { return "research_training" }
        if name.contains("跨学科") { return "interdisciplinary" }
        return nil
    }

    static func matches(_ regex: NSRegularExpression, in text: String) -> [[String]] {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { index in
                let sub = match.range(at: index)
                return sub.location == NSNotFound ? "" : ns.substring(with: sub)
            }
        }
    }
}

private struct ProgressCandidate {
    let code: String
    let name: String
    let identity: String
    let category: String?
    let inScope: Bool
    let reliable: Bool
}

func curriculumGrades(from report: GradesReport) -> (courses: [CurriculumGrade], incomplete: Bool) {
    let allCourses = report.terms.flatMap(\.rows)
    var titleCounts: [String: Int] = [:]
    for row in allCourses {
        let trimmed = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        titleCounts[trimmed, default: 0] += 1
    }

    let courses = allCourses.map { course -> CurriculumGrade in
        let trimmedName = course.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let exam = course.examType ?? ""
        let retakeAmbiguous = (titleCounts[trimmedName] ?? 0) > 1 || exam.contains("重修") || exam.contains("补考")
        let creditsDecimal = CurriculumCreditFormat.parseDecimal(course.creditsText)
        let validCredits = creditsDecimal.map { $0 > .zero } ?? false
        let parsedScore = parseGradeScore(course.scoreText)
        let outcome: CurriculumGradeOutcome
        if retakeAmbiguous || parsedScore == nil || !validCredits {
            outcome = .review
        } else if let parsedScore, parsedScore >= 60.0 {
            outcome = .passed
        } else {
            outcome = .notPassed
        }
        return CurriculumGrade(
            id: "\(course.term.year)|\(course.term.term)|\(course.ordinal)",
            code: nil,
            name: course.name,
            credits: creditsDecimal,
            nature: course.nature,
            outcome: outcome
        )
    }

    let incomplete = report.terms.isEmpty || report.terms.contains { $0.state.name != "LOADED" }
    return (courses, incomplete)
}

private func parseGradeScore(_ raw: String?) -> Double? {
    guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    switch value {
    case "优秀": return 95.0
    case "良好": return 85.0
    case "中等": return 75.0
    case "及格": return 65.0
    case "不及格", "不通过": return 40.0
    case "通过": return 80.0
    default:
        guard let numeric = Double(value), numeric.isFinite, (0.0...100.0).contains(numeric) else { return nil }
        return numeric
    }
}

func calculateCurriculumProgress(
    major: CurriculumCatalog.Major,
    detail: CurriculumCatalog.Detail,
    catalog: CurriculumCatalog.CourseNames?,
    generalElectives: CurriculumCatalog.Electives?,
    directionCode: String?,
    grades: [CurriculumGrade],
    manualCategories: [String: String] = [:]
) -> CurriculumCreditProgress {
    let modules = major.additiveModules.filter { ProgressMatcher.moduleKey($0.name) != nil }
    var groupedModules: [(key: String, group: [CurriculumCatalog.CreditModule])] = []
    var indexByKey: [String: Int] = [:]
    for module in modules {
        guard let key = ProgressMatcher.moduleKey(module.name) else { continue }
        if let idx = indexByKey[key] {
            groupedModules[idx].group.append(module)
        } else {
            indexByKey[key] = groupedModules.count
            groupedModules.append((key, [module]))
        }
    }
    let moduleNameByKey = Dictionary(
        groupedModules.compactMap { item in item.group.first.map { (item.key, $0.name) } },
        uniquingKeysWith: { first, _ in first }
    )
    let validModuleKeys = Set(groupedModules.map(\.key))
    let combined = modules.contains {
        let key = ProgressMatcher.moduleKey($0.name)
        return key == "under_required" || key == "under_elective"
    }
    let allowedCategories = combined ? ProgressMatcher.allowedCombinedCategories : ProgressMatcher.allowedNormalCategories

    func groupCategory(_ group: CurriculumCatalog.CourseGroup, _ course: CurriculumCatalog.Course) -> String? {
        if group.title.contains("第二课堂") { return nil }
        guard allowedCategories.contains(group.category) else { return nil }
        let isRequired = course.required ?? true
        if combined {
            if (group.title.contains("专业必修") && !isRequired) ||
                (group.title.contains("专业选修") && isRequired) {
                return nil
            }
            return isRequired ? "under_required" : "under_elective"
        }
        return group.category
    }

    let candidates: [ProgressCandidate] = detail.courseGroups.flatMap { group in
        group.courses.map { course -> ProgressCandidate in
            let code = ProgressMatcher.key(course.courseCode)
            let resolvedName: String = {
                if let override = course.nameOverride, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return override
                }
                if let rawCode = course.courseCode, let entry = catalog?.courses[rawCode]?.first {
                    return entry
                }
                return ""
            }()
            let noteText = course.note ?? ""
            let noteMatches = ProgressMatcher.matches(ProgressMatcher.direction, in: noteText)
            let realNoteDirections = noteMatches
                .map { ProgressMatcher.key($0[1]) }
                .filter { !$0.isEmpty && !ProgressMatcher.nonDirectionKeys.contains($0) }
            let markerMatches = !ProgressMatcher.matches(ProgressMatcher.directionMarker, in: noteText).isEmpty
            let noteHasDirection = !realNoteDirections.isEmpty || (
                markerMatches && noteMatches.allSatisfy { !ProgressMatcher.nonDirectionKeys.contains(ProgressMatcher.key($0[1])) }
            )
            let noteCodes: Set<String> = if noteHasDirection && !realNoteDirections.isEmpty {
                Set(detail.directions.filter { dir in
                    let dirCodeKey = ProgressMatcher.key(dir.code)
                    let dirNameKey = ProgressMatcher.key(dir.name)
                    return realNoteDirections.contains { $0 == dirCodeKey || $0 == dirNameKey }
                }.map(\.code))
            } else {
                []
            }
            let structured = Set(course.directionCodes)
            let validDirection: Bool = switch (noteHasDirection, structured.isEmpty) {
            case (true, _) where noteCodes.count != 1:
                false
            case (true, false) where structured != noteCodes:
                false
            case (true, _):
                directionCode.map { noteCodes.contains($0) } ?? false
            case (false, false):
                directionCode.map { structured.contains($0) } ?? false
            default:
                true
            }
            let inScope = group.scope == "major" && course.stage != "M" && course.stage != "D" && validDirection
            let identity = code.isEmpty ? "o:\(course.offeringId)" : "c:\(code)"
            return ProgressCandidate(
                code: code,
                name: ProgressMatcher.key(resolvedName),
                identity: identity,
                category: groupCategory(group, course),
                inScope: inScope,
                reliable: !course.needsReview
            )
        }
    }

    let geTarget = combined ? "under_elective" : "general_elective"
    let electiveCandidates: [ProgressCandidate] = (generalElectives?.modules ?? []).flatMap { module in
        module.courses.map { course in
            let code = ProgressMatcher.key(course.courseCode)
            return ProgressCandidate(
                code: code,
                name: ProgressMatcher.key(course.courseName),
                identity: code.isEmpty ? "e:\(module.moduleId):\(course.courseName)" : "c:\(code)",
                category: geTarget,
                inScope: true,
                reliable: true
            )
        }
    }

    func index(_ items: [ProgressCandidate], by key: (ProgressCandidate) -> String) -> [String: [ProgressCandidate]] {
        var result: [String: [ProgressCandidate]] = [:]
        for item in items {
            let k = key(item)
            guard !k.isEmpty else { continue }
            result[k, default: []].append(item)
        }
        return result
    }

    func distinctIdentities(_ items: [ProgressCandidate]) -> [ProgressCandidate] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.identity).inserted }
    }

    let primaryByCode = index(candidates) { $0.code }
    let primaryByName = index(candidates) { $0.name }
    let electiveByCode = index(electiveCandidates) { $0.code }
    let electiveByName = index(electiveCandidates) { $0.name }

    var review: [CurriculumGrade] = []
    var assignments: [String: [(String, CurriculumGrade)]] = [:]
    var manualBuckets: [String: (category: String, grades: [CurriculumGrade])] = [:]
    var manualOrder: [String] = []

    func routeUnmatched(_ grade: CurriculumGrade) {
        guard let credits = grade.credits, credits > .zero else {
            review.append(grade)
            return
        }
        let courseKey = curriculumManualCourseKey(for: grade)
        if let manualCategory = manualCategories[courseKey], validModuleKeys.contains(manualCategory) {
            if manualBuckets[courseKey] == nil {
                manualOrder.append(courseKey)
                manualBuckets[courseKey] = (category: manualCategory, grades: [grade])
            } else {
                manualBuckets[courseKey]!.grades.append(grade)
            }
        } else {
            review.append(grade)
        }
    }

    for grade in grades {
        if grade.outcome == .notPassed { continue }
        guard let credits = grade.credits, credits > .zero else {
            review.append(grade)
            continue
        }
        guard grade.outcome != .review else {
            routeUnmatched(grade)
            continue
        }
        let code = ProgressMatcher.key(grade.code)
        let name = ProgressMatcher.key(grade.name)
        if code.isEmpty && name.isEmpty {
            routeUnmatched(grade)
            continue
        }
        let natureKey = ProgressMatcher.key(grade.nature)
        let isExplicitGe = ProgressMatcher.generalElectiveNatureKeys.contains(natureKey)
        let isExplicitRequired = ProgressMatcher.explicitRequiredNatureKeys.contains(natureKey)

        let hits: [ProgressCandidate]
        let allNameHits: [ProgressCandidate]
        if !code.isEmpty {
            hits = primaryByCode[code] ?? electiveByCode[code] ?? []
            allNameHits = []
        } else if isExplicitGe {
            let gePrimary = (primaryByName[name] ?? []).filter { $0.category == geTarget }
            hits = distinctIdentities(gePrimary + (electiveByName[name] ?? []))
            allNameHits = hits
        } else {
            let primary = primaryByName[name]
            hits = primary ?? electiveByName[name] ?? []
            if isExplicitRequired, let primary, primary.contains(where: { candidate in
                candidate.inScope && candidate.category.map { ProgressMatcher.requiredCategories.contains($0) } == true
            }) {
                allNameHits = primary
            } else {
                allNameHits = (primaryByName[name] ?? []) + (electiveByName[name] ?? [])
            }
        }

        let eligible = hits.filter(\.inScope)
        let categories = Set(eligible.map(\.category))
        let ids = Set(eligible.map(\.identity))
        let ambiguousName = code.isEmpty && Set(allNameHits.map(\.identity)).count > 1

        let category: String?
        if !ambiguousName, !eligible.isEmpty, eligible.allSatisfy(\.reliable),
           categories.count == 1, ids.count == 1, let single = categories.first ?? nil {
            category = single
        } else if !hits.isEmpty {
            category = nil
        } else if isExplicitGe {
            category = geTarget
        } else {
            category = nil
        }

        guard let category, validModuleKeys.contains(category) else {
            routeUnmatched(grade)
            continue
        }
        let identity: String = if ids.count == 1, let singleId = ids.first {
            singleId
        } else if !code.isEmpty {
            "c:\(code)"
        } else {
            "n:\(name)"
        }
        assignments[identity, default: []].append((category, grade))
    }

    var earned: [String: Decimal] = [:]
    for attempts in assignments.values {
        let categories = Set(attempts.map(\.0))
        guard categories.count == 1, let category = categories.first else {
            for attempt in attempts {
                routeUnmatched(attempt.1)
            }
            continue
        }
        guard let maxCredit = attempts.compactMap(\.1.credits).max() else { continue }
        earned[category, default: .zero] += maxCredit
    }

    var manualAssignments: [CurriculumManualAssignment] = []
    for courseKey in manualOrder {
        guard let bucket = manualBuckets[courseKey],
              let first = bucket.grades.first,
              let maxCredit = bucket.grades.compactMap(\.credits).max() else {
            continue
        }
        earned[bucket.category, default: .zero] += maxCredit
        manualAssignments.append(
            CurriculumManualAssignment(
                courseKey: courseKey,
                name: first.name,
                credits: maxCredit,
                categoryKey: bucket.category,
                categoryName: moduleNameByKey[bucket.category] ?? bucket.category
            )
        )
    }

    let lines: [CurriculumCreditProgressLine] = groupedModules.map { item in
        let key = item.key
        let group = item.group
        let values = group.map { CurriculumCreditFormat.parseDecimal($0.minCredits) }
        let conflicted = detail.conflicts.contains { conflict in
            ProgressMatcher.moduleKey(conflict.moduleName) == key ||
                group.contains { $0.name == conflict.moduleName }
        }
        let groupConflict = detail.courseGroups.contains { courseGroup in
            courseGroup.scope == "major" && group.contains { module in
                guard let summary = CurriculumCreditFormat.parseDecimal(module.minCredits) else { return false }
                let groupValue = CurriculumCreditFormat.parseDecimal(courseGroup.minCredits)
                let ruleKey = ProgressMatcher.key(courseGroup.selectionRule)
                let ruleValue = ProgressMatcher.matches(ProgressMatcher.totalRule, in: ruleKey)
                    .first?
                    .dropFirst()
                    .first
                    .flatMap { CurriculumCreditFormat.parseDecimal($0) }
                guard ProgressMatcher.key(module.name) == ProgressMatcher.key(courseGroup.title) else { return false }
                return [groupValue, ruleValue].compactMap { $0 }.contains { $0 != summary }
            }
        }
        let required: Decimal? = {
            guard !conflicted, !groupConflict, let firstValue = values.first ?? nil, firstValue >= .zero,
                  values.allSatisfy({ $0 == firstValue }) else {
                return nil
            }
            return firstValue
        }()
        let completed = earned[key] ?? .zero
        let remaining = required.map { max(.zero, $0 - completed) }
        return CurriculumCreditProgressLine(
            key: key,
            name: group.first?.name ?? key,
            earned: completed,
            required: required,
            remaining: remaining
        )
    }

    return CurriculumCreditProgress(categories: lines, review: review, manualAssignments: manualAssignments)
}
