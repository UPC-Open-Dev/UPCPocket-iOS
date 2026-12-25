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
        let officialUrl: String?
        let pageCount: Int
        let sourceEdition: String?

        init(sourceId: String, officialUrl: String?, pageCount: Int, sourceEdition: String? = nil) {
            self.sourceId = sourceId
            self.officialUrl = officialUrl
            self.pageCount = pageCount
            self.sourceEdition = sourceEdition
        }

        func pageURL(_ page: Int) -> URL? {
            guard let officialUrl,
                  let url = CurriculumCatalog.officialURL(officialUrl),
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
        let detailStatus: String?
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

    struct Entry: Identifiable, Hashable {
        var id: String { major.id }
        let cohort: String
        let college: College
        let major: Major

        static func == (lhs: Entry, rhs: Entry) -> Bool {
            lhs.cohort == rhs.cohort && lhs.college.id == rhs.college.id && lhs.major.majorId == rhs.major.majorId
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(cohort)
            hasher.combine(college.id)
            hasher.combine(major.majorId)
        }
    }

    struct MajorShard: Decodable { let majors: [Major] }
    struct DetailShard: Decodable { let majors: [Detail] }
    struct CourseNames: Decodable { let courses: [String: [String]] }

    fileprivate struct Field: CodingKey {
        let stringValue: String
        init?(stringValue: String) { self.stringValue = stringValue }
        let intValue: Int? = nil
        init?(intValue: Int) { return nil }
    }

    struct Detail: Decodable {
        let majorId: String
        let detailNotes: [String]
        let sections: [TextSection]
        let directions: [Direction]
        let courseGroups: [CourseGroup]
        let conflicts: [Conflict]

        init(
            majorId: String,
            detailNotes: [String] = [],
            sections: [TextSection] = [],
            directions: [Direction] = [],
            courseGroups: [CourseGroup] = [],
            conflicts: [Conflict] = []
        ) {
            self.majorId = majorId
            self.detailNotes = detailNotes
            self.sections = sections
            self.directions = directions
            self.courseGroups = courseGroups
            self.conflicts = conflicts
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            majorId = try c.value(String.self, "id", "majorId")
            detailNotes = try c.optional([String].self, "dn", "detailNotes") ?? []
            sections = try c.optional([TextSection].self, "sec", "sections") ?? []
            directions = try c.optional([Direction].self, "dir", "directions") ?? []
            courseGroups = try c.optional([CourseGroup].self, "cg", "courseGroups") ?? []
            conflicts = try c.optional([Conflict].self, "cf", "conflicts") ?? []
        }
    }

    struct Direction: Decodable, Identifiable, Equatable {
        var id: String { code }
        let code: String
        let name: String
        let note: String?

        init(code: String, name: String, note: String? = nil) {
            self.code = code
            self.name = name
            self.note = note
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            code = try c.value(String.self, "c", "code")
            name = try c.value(String.self, "n", "name")
            note = try c.optional(String.self, "no", "note")
        }
    }

    struct TextSection: Decodable, Identifiable {
        let id: String
        let title: String
        let paragraphs: [String]
        let bullets: [String]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            id = try c.value(String.self, "i", "id")
            title = try c.value(String.self, "ti", "title")
            paragraphs = try c.optional([String].self, "p", "paragraphs") ?? []
            bullets = try c.optional([String].self, "b", "bullets") ?? []
        }
    }

    struct Conflict: Decodable {
        let moduleName: String
        let description: String
        init(moduleName: String = "", description: String) {
            self.moduleName = moduleName
            self.description = description
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            moduleName = try c.optional(String.self, "mn", "moduleName") ?? ""
            description = try c.value(String.self, "ds", "description")
        }
    }

    struct CourseGroup: Decodable, Identifiable {
        var id: String { groupId }
        let groupId: String
        let title: String
        let scope: String
        let category: String
        let minCredits: String?
        let selectionRule: String?
        let courses: [Course]

        init(
            groupId: String,
            title: String,
            scope: String = "major",
            category: String = "",
            minCredits: String? = nil,
            selectionRule: String? = nil,
            courses: [Course] = []
        ) {
            self.groupId = groupId
            self.title = title
            self.scope = scope
            self.category = category
            self.minCredits = minCredits
            self.selectionRule = selectionRule
            self.courses = courses
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            groupId = try c.value(String.self, "i", "groupId")
            title = try c.value(String.self, "ti", "title")
            scope = try c.optional(String.self, "sc", "scope") ?? "major"
            category = try c.optional(String.self, "cat", "category") ?? ""
            minCredits = try c.optional(String.self, "mc", "minCredits")
            selectionRule = try c.optional(String.self, "sr", "selectionRule")
            courses = try c.optional([Course].self, "c", "courses") ?? []
        }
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
        let stage: String?
        let directionCodes: [String]
        let totalHours: String?
        let weeksText: String?
        let note: String?
        let pdfPage: Int
        let needsReview: Bool

        init(
            offeringId: String,
            courseCode: String? = nil,
            nameOverride: String? = nil,
            englishNameOverride: String? = nil,
            credits: String? = nil,
            semesterRaw: String? = nil,
            semesters: [String] = [],
            required: Bool? = true,
            isPractice: Bool? = false,
            isCore: Bool? = false,
            stage: String? = nil,
            directionCodes: [String] = [],
            totalHours: String? = nil,
            weeksText: String? = nil,
            note: String? = nil,
            pdfPage: Int = 1,
            needsReview: Bool = false
        ) {
            self.offeringId = offeringId
            self.courseCode = courseCode
            self.nameOverride = nameOverride
            self.englishNameOverride = englishNameOverride
            self.credits = credits
            self.semesterRaw = semesterRaw
            self.semesters = semesters
            self.required = required
            self.isPractice = isPractice
            self.isCore = isCore
            self.stage = stage
            self.directionCodes = directionCodes
            self.totalHours = totalHours
            self.weeksText = weeksText
            self.note = note
            self.pdfPage = pdfPage
            self.needsReview = needsReview
        }

        static func semesterLabel(_ semester: String) -> String {
            semester.hasPrefix("S") ? "夏季学期 \(semester)" : "第 \(semester) 学期"
        }

        var semesterDescription: String? {
            if let raw = semesterRaw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                return "学期 \(raw)"
            }
            let labels = semesters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.map(Self.semesterLabel)
            return labels.isEmpty ? nil : labels.joined(separator: "、")
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Field.self)
            offeringId = try c.value(String.self, "i", "offeringId")
            courseCode = try c.optional(String.self, "c", "courseCode")
            nameOverride = try c.optional(String.self, "no", "nameOverride")
            englishNameOverride = try c.optional(String.self, "eo", "englishNameOverride")
            credits = try c.optional(String.self, "cr", "credits")
            semesterRaw = try c.optional(String.self, "sr", "semesterRaw")
            semesters = try c.optional([String].self, "s", "semesters") ?? []
            required = try c.optional(Bool.self, "r", "required") ?? true
            isPractice = try c.optional(Bool.self, "p", "isPractice") ?? false
            isCore = try c.optional(Bool.self, "co", "isCore") ?? false
            stage = try c.optional(String.self, "st", "stage")
            directionCodes = try c.optional([String].self, "d", "directionCodes") ?? []
            totalHours = try c.optional(String.self, "th", "totalHours")
            weeksText = try c.optional(String.self, "w", "weeksText")
            note = try c.optional(String.self, "n", "note")
            pdfPage = try c.optional(Int.self, "pg", "pdfPage") ?? 1
            needsReview = try c.optional(Bool.self, "nr", "needsReview") ?? false
        }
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
    private let entryIndicesByCohort: [String: [Int]]

    private struct SearchKey: Hashable, Sendable {
        let rootPath: String
        let query: String
        let cohort: String?
        let college: String?
        let locale: Locale
    }

    private static let searchLock = NSLock()
    private nonisolated(unsafe) static var searchEntries: [SearchKey: [Int]] = [:]

    static func load(bundle: Bundle = .main) throws -> Self {
        guard let root = bundle.resourceURL?.appendingPathComponent("CurriculumResources", isDirectory: true) else {
            throw LoadError.invalidData
        }
        return try load(root: root)
    }

    static func loadAsync(bundle: Bundle = .main) async throws -> Self {
        guard let root = bundle.resourceURL?.appendingPathComponent("CurriculumResources", isDirectory: true) else {
            throw LoadError.invalidData
        }
        if let cached = Self.cache.catalog(for: root) {
            return cached
        }
        return try await offMain { try Self.load(root: root) }
    }

    static func load(root: URL) throws -> Self {
        if let cached = Self.cache.catalog(for: root) { return cached }
        let header = try open(root: root)
        let entries = try header.entries(in: header.shardLocations(cohort: nil, college: nil))
        let catalog = Self(root: root, index: header.index, entries: entries,
                           entryIndicesByCohort: Dictionary(grouping: entries.indices) { entries[$0].cohort })
        Self.cache.storeCatalog(catalog, for: root)
        return catalog
    }

    static func openAsync(bundle: Bundle = .main) async throws -> Self {
        guard let root = bundle.resourceURL?.appendingPathComponent("CurriculumResources", isDirectory: true) else {
            throw LoadError.invalidData
        }
        return try await offMain { try open(root: root) }
    }

    static func open(root: URL) throws -> Self {
        if let cached = Self.cache.header(for: root) { return cached }
        let index: Index = try read("index.json", root: root)
        guard index.schemaVersion == 2, !index.cohorts.isEmpty else { throw LoadError.invalidData }
        let header = Self(root: root, index: index, entries: [], entryIndicesByCohort: [:])
        Self.cache.storeHeader(header, for: root)
        return header
    }

    struct DirectoryPage {
        let entries: [Entry]
        let nextShard: Int?
    }

    func directoryPage(query: String, cohort: String?, college: String?, from offset: Int = 0) async throws -> DirectoryPage {
        try await Self.offMain {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let locations = Array(shardLocations(cohort: cohort, college: college).dropFirst(offset))
            // Browsing pages through the same ordered catalog. Search checks every shard in the chosen scope.
            let count = term.isEmpty ? min(4, locations.count) : locations.count
            let rows = try entries(in: Array(locations.prefix(count))).filter {
                try Task.checkCancellation()
                return Self.matches($0, term: term)
            }
            return DirectoryPage(entries: rows, nextShard: count < locations.count ? offset + count : nil)
        }
    }

    func resolveMajorAsync(cohort: String, collegeId: String, majorId: String) async throws -> Entry? {
        try await Self.offMain {
            if let cached = resolveMajor(cohort: cohort, collegeId: collegeId, majorId: majorId) { return cached }
            if let exact = try entries(in: shardLocations(cohort: cohort, college: collegeId)).first(where: { $0.id == majorId }) {
                return exact
            }
            // A saved college ID can predate a reorganization. Stop at the matching shard.
            for location in shardLocations(cohort: cohort, college: nil) where location.1.id != collegeId {
                if let match = try entries(in: [location]).first(where: { $0.id == majorId }) { return match }
            }
            return nil
        }
    }

    private func shardLocations(cohort: String?, college: String?) -> [(String, College)] {
        index.cohorts.filter { cohort == nil || $0.id == cohort }
            .flatMap { year in year.colleges.filter { college == nil || $0.id == college }.map { (year.id, $0) } }
    }

    private func entries(in locations: [(String, College)]) throws -> [Entry] {
        let entries = try locations.flatMap { cohort, college -> [Entry] in
            try Task.checkCancellation()
            let shard: MajorShard
            if let cached = Self.cache.majorShard(root: root, file: college.shardFile) {
                shard = cached
            } else {
                shard = try Self.read(college.shardFile, root: root)
                Self.cache.storeMajorShard(shard, root: root, file: college.shardFile)
            }
            return shard.majors.map { Entry(cohort: cohort, college: college, major: $0) }
        }
        guard Set(entries.map(\.id)).count == entries.count else { throw LoadError.invalidData }
        return entries
    }

    private static func offMain<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let task = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            task.cancel()
        }
    }

    func detail(for major: Major) throws -> (Detail, CourseNames)? {
        guard let ref = major.detailRef else { return nil }
        let shard: DetailShard
        if let cachedShard = Self.cache.detailShard(root: root, ref: ref) {
            shard = cachedShard
        } else {
            let decoded: DetailShard = try Self.read(ref, root: root)
            Self.cache.storeDetailShard(decoded, root: root, ref: ref)
            shard = decoded
        }
        guard let detail = shard.majors.first(where: { $0.majorId == major.id }) else { throw LoadError.invalidData }
        let names: CourseNames
        if let cachedNames = Self.cache.courseNames(root: root, file: index.courseCatalogFile) {
            names = cachedNames
        } else {
            let decoded: CourseNames = try Self.read(index.courseCatalogFile, root: root)
            Self.cache.storeCourseNames(decoded, root: root, file: index.courseCatalogFile)
            names = decoded
        }
        return (detail, names)
    }

    func detailAsync(for major: Major) async throws -> (Detail, CourseNames)? {
        guard let ref = major.detailRef else { return nil }
        if let shard = Self.cache.detailShard(root: root, ref: ref),
           let names = Self.cache.courseNames(root: root, file: index.courseCatalogFile) {
            guard let detail = shard.majors.first(where: { $0.majorId == major.id }) else { throw LoadError.invalidData }
            return (detail, names)
        }
        return try await Self.offMain { try detail(for: major) }
    }

    func electives(for cohort: String) throws -> Electives? {
        guard let path = index.generalElectiveFiles[cohort] else { return nil }
        if let cached = Self.cache.electives(root: root, path: path) {
            return cached
        }
        let decoded: Electives = try Self.read(path, root: root)
        Self.cache.storeElectives(decoded, root: root, path: path)
        return decoded
    }

    func electivesAsync(for cohort: String) async throws -> Electives? {
        guard let path = index.generalElectiveFiles[cohort] else { return nil }
        if let cached = Self.cache.electives(root: root, path: path) {
            return cached
        }
        return try await Self.offMain { try electives(for: cohort) }
    }

    func resolveMajor(cohort: String, collegeId: String, majorId: String) -> Entry? {
        entries.first { $0.cohort == cohort && $0.college.id == collegeId && $0.major.majorId == majorId }
            ?? entries.first { $0.cohort == cohort && $0.major.majorId == majorId }
    }

    func search(_ query: String, cohort: String? = nil, college: String? = nil) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SearchKey(
            rootPath: root.standardizedFileURL.path,
            query: term,
            cohort: cohort,
            college: college,
            locale: .current
        )
        if let matches = Self.searchLock.withLock({ Self.searchEntries[key] }) {
            return matches.map { entries[$0] }
        }
        let candidates = cohort.map { entryIndicesByCohort[$0] ?? [] } ?? Array(entries.indices)
        let matches = candidates.filter { index in
            let entry = entries[index]
            guard college == nil || college == entry.college.id else { return false }
            return Self.matches(entry, term: term)
        }
        if term.utf8.count <= 256 {
            Self.searchLock.withLock {
                if Self.searchEntries[key] == nil, Self.searchEntries.count >= 24 {
                    Self.searchEntries.removeAll(keepingCapacity: true)
                }
                Self.searchEntries[key] = matches
            }
        }
        return matches.map { entries[$0] }
    }

    private static func matches(_ entry: Entry, term: String) -> Bool {
        term.isEmpty
            || entry.major.majorName.localizedCaseInsensitiveContains(term)
            || (entry.major.majorCode ?? "").localizedCaseInsensitiveContains(term)
            || entry.college.collegeName.localizedCaseInsensitiveContains(term)
            || entry.major.programType.localizedCaseInsensitiveContains(term)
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
        return try JSONDecoder().decode(T.self, from: BundledJSONLoader.data(at: url))
    }

    private static let cache = Cache()

    private struct LRU<Value> {
        let limit: Int
        private var values: [String: Value] = [:]
        private var order: [String] = []

        init(limit: Int) { self.limit = limit }

        mutating func value(for key: String) -> Value? {
            guard let value = values[key] else { return nil }
            touch(key)
            return value
        }

        mutating func store(_ value: Value, for key: String) {
            values[key] = value
            touch(key)
            if order.count > limit {
                values.removeValue(forKey: order.removeFirst())
            }
        }

        private mutating func touch(_ key: String) {
            order.removeAll { $0 == key }
            order.append(key)
        }
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var headers = LRU<CurriculumCatalog>(limit: 2)
        private var catalogs = LRU<CurriculumCatalog>(limit: 2)
        private var majorShards = LRU<MajorShard>(limit: 8)
        private var detailShards = LRU<DetailShard>(limit: 4)
        private var courseNames = LRU<CourseNames>(limit: 2)
        private var electiveShards = LRU<Electives>(limit: 3)

        private static func key(_ root: URL, _ path: String = "") -> String {
            root.standardizedFileURL.path + "/" + path
        }

        func header(for root: URL) -> CurriculumCatalog? {
            lock.withLock { headers.value(for: Self.key(root)) }
        }
        func storeHeader(_ header: CurriculumCatalog, for root: URL) {
            lock.withLock { headers.store(header, for: Self.key(root)) }
        }
        func catalog(for root: URL) -> CurriculumCatalog? {
            lock.withLock { catalogs.value(for: Self.key(root)) }
        }
        func storeCatalog(_ catalog: CurriculumCatalog, for root: URL) {
            lock.withLock { catalogs.store(catalog, for: Self.key(root)) }
        }
        func majorShard(root: URL, file: String) -> MajorShard? {
            lock.withLock { majorShards.value(for: Self.key(root, file)) }
        }
        func storeMajorShard(_ shard: MajorShard, root: URL, file: String) {
            lock.withLock { majorShards.store(shard, for: Self.key(root, file)) }
        }
        func detailShard(root: URL, ref: String) -> DetailShard? {
            lock.withLock { detailShards.value(for: Self.key(root, ref)) }
        }
        func storeDetailShard(_ shard: DetailShard, root: URL, ref: String) {
            lock.withLock { detailShards.store(shard, for: Self.key(root, ref)) }
        }
        func courseNames(root: URL, file: String) -> CourseNames? {
            lock.withLock { courseNames.value(for: Self.key(root, file)) }
        }
        func storeCourseNames(_ names: CourseNames, root: URL, file: String) {
            lock.withLock { courseNames.store(names, for: Self.key(root, file)) }
        }
        func electives(root: URL, path: String) -> Electives? {
            lock.withLock { electiveShards.value(for: Self.key(root, path)) }
        }
        func storeElectives(_ electives: Electives, root: URL, path: String) {
            lock.withLock { electiveShards.store(electives, for: Self.key(root, path)) }
        }
    }
}

private extension KeyedDecodingContainer where Key == CurriculumCatalog.Field {
    func optional<T: Decodable>(_ type: T.Type, _ compact: String, _ legacy: String) throws -> T? {
        let key = Key(stringValue: compact)!
        if contains(key) { return try decodeIfPresent(type, forKey: key) }
        return try decodeIfPresent(type, forKey: Key(stringValue: legacy)!)
    }

    func value<T: Decodable>(_ type: T.Type, _ compact: String, _ legacy: String) throws -> T {
        let key = Key(stringValue: contains(Key(stringValue: compact)!) ? compact : legacy)!
        return try decode(type, forKey: key)
    }
}
