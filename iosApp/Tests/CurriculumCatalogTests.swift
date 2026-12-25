import XCTest
@testable import UPCPocket

final class CurriculumCatalogTests: XCTestCase {
    func testBundledCohortsAndAutomationPlan() throws {
        let catalog = try CurriculumCatalog.load()
        XCTAssertEqual(Set(catalog.index.cohorts.map(\.id)), ["2023", "2024", "2025", "2026"])
        for (cohort, count, electiveCount) in [("2023", 69, 310), ("2024", 81, 316), ("2025", 81, 318), ("2026", 86, 297)] {
            let entries = catalog.entries.filter { $0.cohort == cohort }
            XCTAssertEqual(entries.count, count)
            XCTAssertEqual(catalog.index.cohorts.first { $0.id == cohort }?.colleges.count, 14)
            let electives = try XCTUnwrap(catalog.electives(for: cohort))
            XCTAssertEqual(electives.modules.reduce(0) { $0 + $1.courses.count }, electiveCount)
            for entry in entries where entry.major.detailRef != nil {
                let (detail, _) = try XCTUnwrap(catalog.detail(for: entry.major))
                XCTAssertEqual(detail.majorId, entry.major.id)
            }
        }
        XCTAssertEqual(catalog.entries.count, 317)
        let resourceRoot = try XCTUnwrap(Bundle.main.url(forResource: "CurriculumResources", withExtension: nil))
        let files = try XCTUnwrap(FileManager.default.enumerator(at: resourceRoot, includingPropertiesForKeys: nil))
        XCTAssertEqual(files.compactMap { $0 as? URL }.filter { $0.pathExtension == "lzma" }.count, 118)
        XCTAssertFalse(catalog.search("计算机科学与技术", cohort: "2024", college: "computer").isEmpty)
        let newCohort = try XCTUnwrap(catalog.index.cohorts.first { $0.id == "2026" })
        XCTAssertTrue(Set(["mse", "ocean", "sci", "sem"]).isSubset(of: Set(newCohort.colleges.map(\.id))))
        let link = try XCTUnwrap(newCohort.externalLinks?.first { $0.collegeId == "huicui" })
        XCTAssertNotNil(CurriculumCatalog.officialURL(link.officialUrl))
        let entry = try XCTUnwrap(catalog.search("080801", cohort: "2025", college: "auto")
            .first(where: { $0.major.majorName == "自动化" }))
        XCTAssertEqual(entry.major.graduationMinCredits, "166")
        let (detail, names) = try XCTUnwrap(catalog.detail(for: entry.major))
        XCTAssertEqual(detail.majorId, entry.major.id)
        XCTAssertFalse(detail.courseGroups.flatMap(\.courses).isEmpty)
        XCTAssertFalse(names.courses.isEmpty)
        XCTAssertFalse(try XCTUnwrap(catalog.electives(for: "2026")).modules.isEmpty)
        XCTAssertTrue(catalog.search("不存在的专业", cohort: "2025").isEmpty)
    }

    func test2023VerifiedCreditsFromOfficial754PagePlan() throws {
        let catalog = try CurriculumCatalog.load()
        let electronics = try XCTUnwrap(catalog.search("080701", cohort: "2023", college: "ocean").first)
        let software = try XCTUnwrap(catalog.search("080902", cohort: "2023", college: "computer").first)
        let processSafety = try XCTUnwrap(catalog.search("081306T", cohort: "2023", college: "cce").first)
        XCTAssertEqual(electronics.major.additiveModules.first { $0.name == "选修课程" }?.minCredits, "30")
        XCTAssertEqual(software.major.additiveModules.first { $0.name == "选修课程" }?.minCredits, "32.5")
        XCTAssertEqual(processSafety.major.graduationMinCredits, "171.5")
        XCTAssertEqual(catalog.index.sources.first { $0.sourceId == "2023_official" }?.pageCount, 754)
    }

    func testComputerPlanPageAnchorsAndSoftwareConflict() throws {
        let catalog = try CurriculumCatalog.load()
        let computer = try XCTUnwrap(catalog.search("计算机科学与技术", cohort: "2024", college: "computer")
            .first { $0.major.majorName == "计算机科学与技术" })
        XCTAssertEqual(computer.major.pdfPage, 217)
        let (detail, names) = try XCTUnwrap(catalog.detail(for: computer.major))
        let course = try XCTUnwrap(detail.courseGroups.flatMap(\.courses).first { $0.courseCode == "CST220311080" })
        XCTAssertEqual(course.credits, "8")
        XCTAssertEqual(course.weeksText, "16周")
        XCTAssertEqual(course.semesters, ["8"])
        XCTAssertEqual(course.isPractice, true)
        XCTAssertEqual(course.pdfPage, 225)
        XCTAssertNotNil(names.courses["CST220311080"])
        let computerSource = try XCTUnwrap(catalog.index.sources.first { $0.sourceId == computer.major.sourceId })
        XCTAssertEqual(computerSource.pageURL(computer.major.pdfPage)?.fragment, "page=217")
        XCTAssertEqual(computerSource.pageURL(course.pdfPage)?.fragment, "page=225")

        let software = try XCTUnwrap(catalog.search("软件工程", cohort: "2026", college: "computer")
            .first { $0.major.majorName == "软件工程" })
        let (softwareDetail, _) = try XCTUnwrap(catalog.detail(for: software.major))
        let conflict = try XCTUnwrap(softwareDetail.conflicts.first?.description)
        XCTAssertTrue(conflict.contains("81.5"))
        XCTAssertTrue(conflict.contains("18.5"))
        let ref = try XCTUnwrap(software.major.detailRef)
        let raw = try BundledJSONLoader.data(at: catalog.root.appendingPathComponent(ref))
        let shard = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let majors = try XCTUnwrap(shard["majors"] as? [[String: Any]])
        let rawDetail = try XCTUnwrap(majors.first { $0["id"] as? String == software.major.id })
        let rawConflict = try XCTUnwrap((rawDetail["cf"] as? [[String: Any]])?.first)
        XCTAssertEqual(rawConflict["sv"] as? String, "81.5")
        XCTAssertEqual(rawConflict["sp"] as? Int, 24)
        XCTAssertEqual(rawConflict["dv"] as? String, "18.5")
        XCTAssertEqual(rawConflict["dp"] as? Int, 30)
        let source = try XCTUnwrap(catalog.index.sources.first { $0.sourceId == software.major.sourceId })
        XCTAssertEqual(source.pageURL(24)?.fragment, "page=24")
        XCTAssertEqual(source.pageURL(30)?.fragment, "page=30")
    }

    func testCourseSemesterDescription() throws {
        let catalog = try CurriculumCatalog.load()
        let entry = try XCTUnwrap(catalog.entries.first { $0.major.id == "2024-auto-f1dd9cc8" })
        let (detail, names) = try XCTUnwrap(catalog.detail(for: entry.major))
        let course = try XCTUnwrap(detail.courseGroups.flatMap(\.courses).first { $0.courseCode == "MRX410111031" })
        XCTAssertEqual(names.courses["MRX410111031"]?.first, "中国近现代史纲要")
        XCTAssertNil(course.semesterRaw)
        XCTAssertEqual(course.semesterDescription, "第 1 学期")

        let decoder = JSONDecoder()
        func decodeCourse(_ json: String) throws -> CurriculumCatalog.Course {
            try decoder.decode(CurriculumCatalog.Course.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decodeCourse(#"{"i":"c","sr":"原表说明","s":["1","S1"]}"#).semesterDescription, "学期 原表说明")
        XCTAssertEqual(try decodeCourse(#"{"i":"c","sr":"  ","s":["1","S1","2"]}"#).semesterDescription,
                       "第 1 学期、夏季学期 S1、第 2 学期")
        XCTAssertNil(try decodeCourse(#"{"i":"c","sr":" ","s":[" "]}"#).semesterDescription)
    }

    func testCompactAndLegacyDetailDefaults() throws {
        let samples = [
            #"{"id":"a","cg":[{"i":"g","ti":"Group","c":[{"i":"c"}]}]}"#,
            #"{"majorId":"a","courseGroups":[{"groupId":"g","title":"Group","courses":[{"offeringId":"c"}]}]}"#
        ]
        for sample in samples {
            let detail = try JSONDecoder().decode(CurriculumCatalog.Detail.self, from: Data(sample.utf8))
            let course = try XCTUnwrap(detail.courseGroups.first?.courses.first)
            XCTAssertTrue(detail.sections.isEmpty)
            XCTAssertEqual(course.required, true)
            XCTAssertEqual(course.isPractice, false)
            XCTAssertEqual(course.isCore, false)
            XCTAssertEqual(course.pdfPage, 1)
        }
    }

    func testOnlyOfficialSchoolURLsAreOpened() throws {
        XCTAssertNotNil(CurriculumCatalog.officialURL("https://jwc.upc.edu.cn/document.pdf"))
        XCTAssertNil(CurriculumCatalog.officialURL("http://jwc.upc.edu.cn/document.pdf"))
        XCTAssertNil(CurriculumCatalog.officialURL("https://upc.edu.cn.example.org/document.pdf"))
        XCTAssertNil(CurriculumCatalog.officialURL("https://someone@upc.edu.cn/document.pdf"))
        let source = CurriculumCatalog.Source(sourceId: "sample", officialUrl: "https://jwc.upc.edu.cn/document.pdf#old", pageCount: 10)
        XCTAssertEqual(source.pageURL(15)?.fragment, "page=10")
    }

    @MainActor
    func testServiceDirectoryFindsNativeCurriculumRoute() throws {
        let directory = ServiceDirectory()
        let service = try XCTUnwrap(directory.filtered(category: .study, query: "培养方案").first)
        guard case .curriculum = service.route else { return XCTFail("培养方案应打开原生页面") }
    }

    func testFilteredSearchAndSavedTargetOnlyReadSelectedShard() async throws {
        let bundled = try CurriculumCatalog.load()
        let cohort = try XCTUnwrap(bundled.index.cohorts.first { $0.id == "2024" })
        let college = try XCTUnwrap(cohort.colleges.first { $0.id == "computer" })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shard = root.appendingPathComponent(college.shardFile)
        try FileManager.default.createDirectory(at: shard.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BundledJSONLoader.data(at: bundled.root.appendingPathComponent("index.json"))
            .write(to: root.appendingPathComponent("index.json"))
        try BundledJSONLoader.data(at: bundled.root.appendingPathComponent(college.shardFile)).write(to: shard)

        let scoped = try CurriculumCatalog.open(root: root)
        let entries = try await scoped.directoryPage(query: "计算机科学与技术", cohort: cohort.id, college: college.id).entries
        let entry = try XCTUnwrap(entries.first { $0.major.majorName == "计算机科学与技术" })
        let resolved = try await scoped.resolveMajorAsync(cohort: cohort.id, collegeId: college.id, majorId: entry.id)
        XCTAssertEqual(resolved, entry)
        let header = try await CurriculumCatalog.openAsync()
        let legacy = try await header.resolveMajorAsync(cohort: cohort.id, collegeId: "old-college-id", majorId: entry.id)
        XCTAssertEqual(legacy, entry)
        do {
            _ = try await scoped.directoryPage(query: "计算机", cohort: cohort.id, college: nil)
            XCTFail("Missing shards must not silently return a partial search")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testCancelledSearchDoesNotPublishResults() async throws {
        let header = try await CurriculumCatalog.openAsync()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await header.directoryPage(query: "计算机", cohort: nil, college: nil)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testAsyncCatalogDetailAndElectivesMatchSynchronousAndUseCache() async throws {
        let syncCatalog = try CurriculumCatalog.load()
        let asyncCatalog = try await CurriculumCatalog.loadAsync()
        XCTAssertEqual(asyncCatalog.entries.count, syncCatalog.entries.count)
        XCTAssertEqual(asyncCatalog.index.cohorts.map(\.id), syncCatalog.index.cohorts.map(\.id))

        let entryWithDetail = try XCTUnwrap(syncCatalog.entries.first { $0.major.detailRef != nil })
        let syncDetail = try syncCatalog.detail(for: entryWithDetail.major)
        let asyncDetail = try await asyncCatalog.detailAsync(for: entryWithDetail.major)
        XCTAssertEqual(asyncDetail?.0.majorId, syncDetail?.0.majorId)
        XCTAssertEqual(asyncDetail?.1.courses.count, syncDetail?.1.courses.count)

        if let cohort = syncCatalog.index.generalElectiveFiles.keys.sorted().first {
            let syncElectives = try syncCatalog.electives(for: cohort)
            let asyncElectives = try await asyncCatalog.electivesAsync(for: cohort)
            XCTAssertEqual(asyncElectives?.modules.count, syncElectives?.modules.count)
        }
    }
    func testDirectoryPagesAndFilteredSearchMatchCompleteCatalog() async throws {
        let complete = try CurriculumCatalog.load()
        let header = try await CurriculumCatalog.openAsync()
        var page = try await header.directoryPage(query: "", cohort: nil, college: nil)
        XCTAssertNotNil(page.nextShard)
        XCTAssertLessThan(page.entries.count, complete.entries.count)
        var ids = page.entries.map(\.id)
        while let next = page.nextShard {
            page = try await header.directoryPage(query: "", cohort: nil, college: nil, from: next)
            ids.append(contentsOf: page.entries.map(\.id))
        }
        XCTAssertEqual(ids, complete.entries.map(\.id))

        let filtered = try await header.directoryPage(query: "080902", cohort: "2023", college: "computer")
        XCTAssertEqual(filtered.entries, complete.search("080902", cohort: "2023", college: "computer"))
        let first = try XCTUnwrap(filtered.entries.first)
        let target = try await header.resolveMajorAsync(cohort: first.cohort, collegeId: first.college.id, majorId: first.id)
        XCTAssertEqual(target, first)
    }

    func test2025ElectronicInformationMaterialsPlanAndSupplementalSource() throws {
        let catalog = try CurriculumCatalog.load()
        let entry = try XCTUnwrap(
            catalog.search("080421T", cohort: "2025", college: "mse")
                .first { $0.major.majorName == "电子信息材料" && $0.major.programType == "普通本科" }
        )
        XCTAssertEqual(entry.major.verificationStatus, "verified")
        XCTAssertEqual(entry.major.majorCode, "080421T")
        XCTAssertEqual(entry.major.graduationMinCredits, "166")

        let (detail, names) = try XCTUnwrap(catalog.detail(for: entry.major))
        let courses = detail.courseGroups.flatMap(\.courses)
        XCTAssertEqual(courses.count, 85)
        XCTAssertEqual(courses.filter { $0.isCore == true }.count, 10)
        XCTAssertTrue(courses.contains { $0.courseCode == "SEM234311020" && $0.semesters == ["3"] })
        let aiDesign = try XCTUnwrap(courses.first { $0.courseCode == "MAT602011020" })
        XCTAssertTrue(aiDesign.nameOverride?.contains("人工智能+") == true)

        let source = try XCTUnwrap(catalog.index.sources.first { $0.sourceId == "2025_mse_eim" })
        XCTAssertNil(source.officialUrl)
        XCTAssertFalse((source.sourceEdition ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(source.pageCount, 20)
        XCTAssertNil(source.pageURL(1))

        let electives2025 = try XCTUnwrap(catalog.electives(for: "2025"))
        let progress = calculateCurriculumProgress(
            major: entry.major,
            detail: detail,
            catalog: names,
            generalElectives: electives2025,
            directionCode: nil,
            grades: []
        )
        XCTAssertEqual(progress.categories.count, 6)
    }

}
