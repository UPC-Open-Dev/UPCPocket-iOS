import Foundation

struct CurriculumCatalog {
    struct Index: Decodable {
        let schemaVersion: Int
        let checkedOn: String
        let disclaimer: String
        let courseCatalogFile: String
        let generalElectiveFiles: [String: String]
        let cohorts: [Cohort]
        let sources: [Source]
    }

    struct Source: Decodable {
        let sourceId: String
        let officialUrl: String
        let pageCount: Int

        func pageURL(_ page: Int) -> URL? {
            guard let url = CurriculumCatalog.officialURL(officialUrl),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            parts.fragment = "page=\(min(max(page, 1), max(pageCount, 1)))"
            return parts.url
        }
    }

    struct Cohort: Decodable, Identifiable {
        var id: String { cohort }
        let cohort: String
        let label: String
        let coverageNote: String
        let externalLinks: [ExternalLink]?
        let colleges: [College]
    }

    struct ExternalLink: Decodable, Identifiable {
        var id: String { collegeId }
        let collegeId: String
        let collegeName: String
        let officialUrl: String
        let note: String?
    }

    struct College: Decodable, Identifiable {
        var id: String { collegeId }
        let collegeId: String
        let collegeName: String
        let shardFile: String
    }

    struct Major: Decodable, Identifiable {
        var id: String { majorId }
        let majorId: String
        let majorName: String
        let majorCode: String?
        let programType: String
        let degreeType: String?
        let studyYears: String?
        let graduationMinCredits: String?
        let verificationStatus: String
        let verificationNote: String?
        let additiveModules: [CreditModule]
        let nonAdditiveStats: [OverlappingCredit]
        let secondClassroom: SecondClassroom?
        let trackRules: [String]
        let notes: [String]
        let sourceId: String
        let pdfPage: Int
        let detailRef: String?
    }

    struct CreditModule: Decodable {
        let name: String
        let minCredits: String?
        let recommendedCredits: String?
        let note: String?
    }

    struct OverlappingCredit: Decodable {
        let name: String
        let credits: String?
        let note: String?
    }

    struct SecondClassroom: Decodable { let ruleText: String }

    struct Entry: Identifiable {
        var id: String { major.id }
        let cohort: String
        let college: College
        let major: Major
    }

    struct MajorShard: Decodable { let majors: [Major] }
    struct DetailShard: Decodable { let majors: [Detail] }
    struct CourseNames: Decodable { let courses: [String: [String]] }

    struct Detail: Decodable {
        let majorId: String
        let detailNotes: [String]
        let sections: [TextSection]
        let courseGroups: [CourseGroup]
        let conflicts: [Conflict]
    }

    struct TextSection: Decodable, Identifiable {
        let id: String
        let title: String
        let paragraphs: [String]
        let bullets: [String]
    }

    struct Conflict: Decodable { let description: String }

    struct CourseGroup: Decodable, Identifiable {
        var id: String { groupId }
        let groupId: String
        let title: String
        let minCredits: String?
        let selectionRule: String?
        let courses: [Course]
    }

    struct Course: Decodable, Identifiable {
        var id: String { offeringId }
        let offeringId: String
        let courseCode: String?
        let nameOverride: String?
        let englishNameOverride: String?
        let credits: String?
        let semesterRaw: String?
        let semesters: [String]
        let required: Bool?
        let isPractice: Bool?
        let isCore: Bool?
        let totalHours: String?
        let weeksText: String?
        let note: String?
        let pdfPage: Int
    }

    struct Electives: Decodable {
        let officialUrl: String
        let snapshotNotice: String
        let modules: [ElectiveModule]
    }

    struct ElectiveModule: Decodable, Identifiable {
        var id: String { moduleId }
        let moduleId: String
        let moduleName: String
        let courses: [Elective]
    }

    struct Elective: Decodable {
        let courseCode: String
        let courseName: String
        let credits: String?
        let semesterRaw: String?
    }

    enum LoadError: Error { case invalidData }

    let root: URL
    let index: Index
    let entries: [Entry]

    static func load(bundle: Bundle = .main) throws -> Self {
        guard let root = bundle.resourceURL?.appendingPathComponent("CurriculumResources", isDirectory: true) else {
            throw LoadError.invalidData
        }
        return try load(root: root)
    }

    static func load(root: URL) throws -> Self {
        let index: Index = try read("index.json", root: root)
        guard index.schemaVersion == 2, !index.cohorts.isEmpty else { throw LoadError.invalidData }
        let entries = try index.cohorts.flatMap { cohort in
            try cohort.colleges.flatMap { college -> [Entry] in
                let shard: MajorShard = try read(college.shardFile, root: root)
                return shard.majors.map { Entry(cohort: cohort.id, college: college, major: $0) }
            }
        }
        guard Set(entries.map(\.id)).count == entries.count else { throw LoadError.invalidData }
        return Self(root: root, index: index, entries: entries)
    }

    func detail(for major: Major) throws -> (Detail, CourseNames)? {
        guard let ref = major.detailRef else { return nil }
        let shard: DetailShard = try Self.read(ref, root: root)
        guard let detail = shard.majors.first(where: { $0.majorId == major.id }) else { throw LoadError.invalidData }
        return (detail, try Self.read(index.courseCatalogFile, root: root))
    }

    func electives(for cohort: String) throws -> Electives? {
        guard let path = index.generalElectiveFiles[cohort] else { return nil }
        return try Self.read(path, root: root)
    }

    func search(_ query: String, cohort: String? = nil, college: String? = nil) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            (cohort == nil || cohort == entry.cohort) && (college == nil || college == entry.college.id) &&
            (term.isEmpty || [entry.major.majorName, entry.major.majorCode ?? "", entry.college.collegeName,
                              entry.major.programType].contains { $0.localizedCaseInsensitiveContains(term) })
        }
    }

    static func officialURL(_ raw: String) -> URL? {
        guard let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, let host = parts.host?.lowercased(),
              host == "upc.edu.cn" || host.hasSuffix(".upc.edu.cn") else { return nil }
        return parts.url
    }

    private static func read<T: Decodable>(_ path: String, root: URL) throws -> T {
        let elements = path.split(separator: "/", omittingEmptySubsequences: false)
        guard elements.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }),
              path.hasSuffix(".json") else { throw LoadError.invalidData }
        let url = elements.reduce(root) { $0.appendingPathComponent(String($1)) }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url, options: .mappedIfSafe))
    }
}
