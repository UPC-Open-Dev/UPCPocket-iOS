import CryptoKit
import Foundation
import UPCPocketKit
import XCTest
@testable import UPCPocket

@MainActor
final class GradesSnapshotAndCurriculumProgressTests: XCTestCase {
    func testEncryptedSnapshotRoundTripAndTamperDetection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grades-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("grades-snapshot-v1.json")
        let keyVault = MemoryKeyVault()
        let store = GradesSnapshotStore(fileURL: fileURL, keyVault: keyVault)

        XCTAssertEqual(store.load(), .missing)

        let t1 = GradesTerm(year: "2024-2025", term: "1")
        let t2 = GradesTerm(year: "2024-2025", term: "2")
        let c1 = GradesCourse(
            term: t1,
            ordinal: 0,
            name: "数据结构与算法",
            scoreText: "92",
            creditsText: "4.0",
            nature: "必修",
            examType: "正常考试",
            band: .score90100,
            pendingReason: nil
        )
        let c2 = GradesCourse(
            term: t2,
            ordinal: 0,
            name: "程序设计基础",
            scoreText: "优秀",
            creditsText: "3.0",
            nature: "大类基础",
            examType: nil,
            band: .score90100,
            pendingReason: nil
        )
        let report = GradesReport(
            index: GradesIndex(terms: [t1, t2], currentTerm: t2),
            terms: [
                GradesTermResult(term: t1, state: .loaded, rows: [c1], error: nil, fetchedAtEpochMillis: KotlinLong(longLong: 1_700_000_000_000)),
                GradesTermResult(term: t2, state: .loaded, rows: [c2], error: nil, fetchedAtEpochMillis: KotlinLong(longLong: 1_700_000_005_000)),
            ]
        )
        let snapshot = GradesSnapshot.from(report: report, accountVersion: "acc-v1", savedAtEpochMillis: 1_700_000_010_000)
        try store.save(snapshot)

        let rawDiskText = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(rawDiskText.contains("数据结构"))
        XCTAssertFalse(rawDiskText.contains("acc-v1"))

        guard case .loaded(let reloaded) = store.load() else {
            return XCTFail("Expected encrypted snapshot to load")
        }
        XCTAssertEqual(reloaded, snapshot)
        let restoredReport = reloaded.toGradesReport()
        XCTAssertEqual(restoredReport.terms.count, 2)
        XCTAssertEqual(restoredReport.terms[0].rows.first?.name, "数据结构与算法")
        XCTAssertEqual(restoredReport.terms[1].rows.first?.band?.name, "SCORE_90_100")
        XCTAssertEqual(restoredReport.select(year: nil, term: nil, nature: nil, band: nil, includedOnly: false).summary.earnedCredits, 7.0, accuracy: 0.001)

        // Missing key with existing snapshot file -> .unreadable (not .missing)
        let savedKey = keyVault.key
        keyVault.key = nil
        XCTAssertEqual(store.load(), .unreadable)

        // Wrong key -> .unreadable
        keyVault.key = SymmetricKey(size: .bits256)
        XCTAssertEqual(store.load(), .unreadable)

        // Restoring original key loads again
        keyVault.key = savedKey
        guard case .loaded = store.load() else {
            return XCTFail("Original key should decrypt snapshot")
        }

        let key = try XCTUnwrap(savedKey)
        let encoded = try JSONEncoder().encode(snapshot)
        var oldPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        oldPayload["version"] = 1
        let oldData = try JSONSerialization.data(withJSONObject: oldPayload)
        let oldBox = try AES.GCM.seal(oldData, using: key)
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rawDiskText.utf8)) as? [String: Any])
        envelope["ciphertext"] = try XCTUnwrap(oldBox.combined).base64EncodedString()
        try JSONSerialization.data(withJSONObject: envelope).write(to: fileURL)
        XCTAssertEqual(store.load(), .missing)

        // Corrupted envelope -> .unreadable
        try Data("{\"corrupt\":true}".utf8).write(to: fileURL)
        XCTAssertEqual(store.load(), .unreadable)

        try store.clear()
        XCTAssertEqual(store.load(), .missing)
    }

    func testGradesModelPersistsAcrossCancelAttemptAndClearsOnAccountChange() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grades-model-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("grades-snapshot-v1.json")
        let keyVault = MemoryKeyVault()
        let store = GradesSnapshotStore(fileURL: fileURL, keyVault: keyVault)

        let accountVault = TestGradesAccountVault()
        accountVault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010101", password: "secret"),
            version: "v1"
        )
        let account = SchoolAccountModel(vault: accountVault)
        account.restore()

        let term = GradesTerm(year: "2024-2025", term: "1")
        let report1 = GradesReport(
            index: GradesIndex(terms: [term], currentTerm: term),
            terms: [
                GradesTermResult(
                    term: term,
                    state: .loaded,
                    rows: [
                        GradesCourse(
                            term: term,
                            ordinal: 0,
                            name: "高等数学",
                            scoreText: "88",
                            creditsText: "5.0",
                            nature: "必修",
                            examType: nil,
                            band: .score8089,
                            pendingReason: nil
                        ),
                    ],
                    error: nil,
                    fetchedAtEpochMillis: KotlinLong(longLong: 1_700_000_000_000)
                ),
            ]
        )

        let service = StubGradesService(report: report1)
        let model = GradesModel(service: service, snapshotStore: store, nowMillis: { 1_700_000_050_000 })
        model.restore(account: account)
        XCTAssertEqual(model.cacheStatus, .missing)

        await model.start()
        XCTAssertNotNil(model.presentedReport)
        XCTAssertEqual(model.cacheStatus, .ready(savedAtEpochMillis: 1_700_000_050_000, incomplete: false))

        // Leaving the page via cancelActiveAttempt keeps offline snapshot for saved accounts
        model.cancelActiveAttempt()
        XCTAssertNotNil(model.presentedReport)

        let saved = store.load()
        service.savedResult = .failure(.authRequired)
        service.report = GradesReport(index: report1.index, terms: [
            GradesTermResult(term: term, state: .failed, rows: [], error: .network, fetchedAtEpochMillis: nil)
        ])
        await model.start()
        let web = try XCTUnwrap(model.presentedAttempt)
        await model.complete(id: web.id, landing: "fixture", cookies: [])
        await model.sheetDismissed(id: web.id)
        XCTAssertTrue(model.presentsWebReport)
        XCTAssertEqual(model.presentedReport?.terms.first?.state.name, "FAILED")
        XCTAssertEqual(model.presentedAccountReport?.terms.first?.rows.first?.name, "高等数学")
        XCTAssertEqual(store.load(), saved)
        model.cancelActiveAttempt()
        XCTAssertFalse(model.presentsWebReport)
        XCTAssertEqual(model.presentedReport?.terms.first?.rows.first?.name, "高等数学")

        // Fresh model restores offline without calling network
        let freshModel = GradesModel(service: service, snapshotStore: store)
        freshModel.restore(account: account)
        XCTAssertEqual(freshModel.presentedReport?.terms.first?.rows.first?.name, "高等数学")
        XCTAssertEqual(freshModel.cacheStatus, .ready(savedAtEpochMillis: 1_700_000_050_000, incomplete: false))

        // Switching account refuses old snapshot and clears cleanly
        accountVault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010102", password: "secret"),
            version: "v2"
        )
        account.restore()
        freshModel.restore(account: account)
        XCTAssertNil(freshModel.presentedReport)
        XCTAssertEqual(freshModel.cacheStatus, .missing)

        // clearForAccountChange deletes file
        try await model.clearForAccountChange()
        XCTAssertEqual(store.load(), .missing)
    }

    func testPartialSyncRetainsPreviouslyLoadedTermAndFlagsIncomplete() {
        let t1 = GradesTerm(year: "2024-2025", term: "1")
        let t2 = GradesTerm(year: "2024-2025", term: "2")
        let c1 = GradesCourse(term: t1, ordinal: 0, name: "课程甲", scoreText: "90", creditsText: "2", nature: "必修", examType: nil, band: .score90100, pendingReason: nil)
        let c2 = GradesCourse(term: t2, ordinal: 0, name: "课程乙", scoreText: "85", creditsText: "3", nature: "选修", examType: nil, band: .score8089, pendingReason: nil)
        let fullPrior = GradesReport(
            index: GradesIndex(terms: [t1, t2], currentTerm: t2),
            terms: [
                GradesTermResult(term: t1, state: .loaded, rows: [c1], error: nil, fetchedAtEpochMillis: KotlinLong(longLong: 100)),
                GradesTermResult(term: t2, state: .loaded, rows: [c2], error: nil, fetchedAtEpochMillis: KotlinLong(longLong: 200)),
            ]
        )
        let partialLatest = GradesReport(
            index: GradesIndex(terms: [t1, t2], currentTerm: t2),
            terms: [
                GradesTermResult(term: t1, state: .loaded, rows: [c1], error: nil, fetchedAtEpochMillis: KotlinLong(longLong: 300)),
                GradesTermResult(term: t2, state: .failed, rows: [], error: .network, fetchedAtEpochMillis: nil),
            ]
        )

        let merged = GradesSnapshot.mergeReport(latest: partialLatest, retainingLoadedFrom: fullPrior)
        XCTAssertTrue(merged.incomplete)
        XCTAssertEqual(merged.report.terms[1].rows.first?.name, "课程乙")
    }

    func testCurriculumProgressCreditMathNormalizationAndRetakeDeduplication() {
        let major = makeMajor(
            additiveModules: [
                makeModule("大类基础课程", minCredits: "4.25"),
                makeModule("专业选修课程", minCredits: "2"),
            ]
        )
        let detail = CurriculumCatalog.Detail(
            majorId: "m",
            courseGroups: [
                CurriculumCatalog.CourseGroup(
                    groupId: "g1",
                    title: "大类基础课程",
                    scope: "major",
                    category: "foundation",
                    courses: [CurriculumCatalog.Course(offeringId: "o1", courseCode: "A1", nameOverride: "数学（1）")]
                ),
                CurriculumCatalog.CourseGroup(
                    groupId: "g2",
                    title: "专业选修课程",
                    scope: "major",
                    category: "major_elective",
                    courses: [CurriculumCatalog.Course(offeringId: "o2", courseCode: "B1", nameOverride: "另一门", required: false)]
                ),
            ]
        )
        let grades = [
            CurriculumGrade(code: "A1", name: "另一门", credits: Decimal(string: "1.5"), outcome: .passed),
            CurriculumGrade(code: nil, name: "数学(1)", credits: Decimal(string: "1.5"), outcome: .passed),
            CurriculumGrade(code: "B1", name: "数学（1）", credits: Decimal(string: "0.75"), outcome: .passed),
        ]
        let progress = calculateCurriculumProgress(
            major: major,
            detail: detail,
            catalog: nil,
            generalElectives: nil,
            directionCode: nil,
            grades: grades
        )
        XCTAssertEqual(progress.categories.count, 2)
        XCTAssertEqual(progress.categories[0].earned, Decimal(string: "1.5"))
        XCTAssertEqual(progress.categories[0].remaining, Decimal(string: "2.75"))
        XCTAssertEqual(progress.categories[1].earned, Decimal(string: "0.75"))
        XCTAssertTrue(progress.review.isEmpty)
        XCTAssertEqual(CurriculumCreditFormat.format(Decimal(string: "2.750")!), "2.75")
        XCTAssertEqual(CurriculumCreditFormat.format(Decimal(string: "4.00")!), "4")
    }

    func testCurriculumProgressDirectionsGeneralElectivesConflictsAndCombinedModules() {
        let major = makeMajor(
            majorName: "本研一体",
            additiveModules: [
                makeModule("本科阶段必修课程", minCredits: "100"),
                makeModule("本科阶段选修课程", minCredits: "20"),
            ]
        )
        let detail = CurriculumCatalog.Detail(
            majorId: "m",
            directions: [
                CurriculumCatalog.Direction(code: "海洋油气工程", name: "海洋油气工程"),
                CurriculumCatalog.Direction(code: "石油工程", name: "石油工程"),
            ],
            courseGroups: [
                CurriculumCatalog.CourseGroup(
                    groupId: "g1",
                    title: "专业核心课程",
                    scope: "major",
                    category: "major_required",
                    courses: [
                        CurriculumCatalog.Course(offeringId: "req1", courseCode: "R1", nameOverride: "必修课", required: true),
                        CurriculumCatalog.Course(offeringId: "elec1", courseCode: "E1", nameOverride: "方向选修", required: false, stage: "B", note: "方向：海洋油气工程"),
                        CurriculumCatalog.Course(offeringId: "elec2", courseCode: "E2", nameOverride: "他方向", required: false, directionCodes: ["石油工程"]),
                        CurriculumCatalog.Course(offeringId: "grad1", courseCode: "G1", nameOverride: "研课", required: true, stage: "M"),
                    ]
                ),
            ]
        )
        let electives = CurriculumCatalog.Electives(
            officialUrl: "",
            snapshotNotice: "",
            modules: [
                CurriculumCatalog.ElectiveModule(
                    moduleId: "ge",
                    moduleName: "通识",
                    courses: [CurriculumCatalog.Elective(courseCode: "GE1", courseName: "通识好课", credits: nil, semesterRaw: nil)]
                ),
            ]
        )
        let unknown = CurriculumGrade(code: "X1", name: "未知课程", credits: Decimal(string: "2"), nature: "选修", outcome: .passed)
        let wrongDir = CurriculumGrade(code: "E2", name: "他方向", credits: Decimal(string: "2"), nature: "选修", outcome: .passed)
        let grad = CurriculumGrade(code: "G1", name: "研课", credits: Decimal(string: "2"), nature: "必修", outcome: .passed)
        let progress = calculateCurriculumProgress(
            major: major,
            detail: detail,
            catalog: nil,
            generalElectives: electives,
            directionCode: "海洋油气工程",
            grades: [
                CurriculumGrade(code: "R1", name: "必修课", credits: Decimal(string: "3"), outcome: .passed),
                CurriculumGrade(code: "E1", name: "方向选修", credits: Decimal(string: "2.5"), outcome: .passed),
                CurriculumGrade(code: "GE1", name: "通识好课", credits: Decimal(string: "1.5"), outcome: .passed),
                CurriculumGrade(code: "GE2", name: "未入库公选", credits: Decimal(string: "1"), nature: "公共选修", outcome: .passed),
                wrongDir,
                grad,
                unknown,
            ]
        )
        XCTAssertEqual(progress.categories[0].earned, Decimal(string: "3"))
        XCTAssertEqual(progress.categories[1].earned, Decimal(string: "5"))
        XCTAssertEqual(progress.review, [wrongDir, grad, unknown])

        // Conflict voids required threshold
        let conflictedDetail = CurriculumCatalog.Detail(
            majorId: "m",
            courseGroups: detail.courseGroups,
            conflicts: [CurriculumCatalog.Conflict(moduleName: "本科阶段必修课程", description: "冲突")]
        )
        let conflicted = calculateCurriculumProgress(major: major, detail: conflictedDetail, catalog: nil, generalElectives: electives, directionCode: nil, grades: [])
        XCTAssertNil(conflicted.categories[0].required)
        XCTAssertNil(conflicted.categories[0].remaining)
        XCTAssertEqual(conflicted.categories[1].required, Decimal(string: "20"))
    }

    func testSaved2023DirectionResolvesAndClearsForBothPages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let targetURL = dir.appendingPathComponent("target-v1.json")
        let catalog = try CurriculumCatalog.load()
        let entry = try XCTUnwrap(catalog.search("080902", cohort: "2023", college: "computer").first)
        let account = SchoolAccountModel(vault: TestGradesAccountVault())
        account.restore()
        let targetStore = CurriculumTargetStore(fileURL: targetURL)
        try targetStore.save(cohort: entry.cohort, collegeId: entry.college.id, majorId: entry.major.id,
                             directionCode: "B", account: account)
        let restoredStore = CurriculumTargetStore(fileURL: targetURL)
        restoredStore.restore(account: account)
        let target = try XCTUnwrap(restoredStore.target)
        XCTAssertTrue(target.matches(entry))
        let resolved = try XCTUnwrap(catalog.resolveMajor(cohort: target.cohort, collegeId: target.collegeId, majorId: target.majorId))
        XCTAssertEqual(resolved, entry)
        let detail = try XCTUnwrap(catalog.detail(for: resolved.major)?.0)
        XCTAssertEqual(detail.directions.first { $0.code == target.directionCode }?.name, "工业互联网软件开发")
        try restoredStore.clear()
        XCTAssertNil(restoredStore.target)
        let reopened = CurriculumTargetStore(fileURL: targetURL)
        reopened.restore(account: account)
        XCTAssertNil(reopened.target)
    }

    func testCurriculumTargetStoreAccountBindingAndBundledMajorEndToEnd() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("target-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let targetURL = dir.appendingPathComponent("target-v1.json")
        let targetStore = CurriculumTargetStore(fileURL: targetURL)

        let vault = TestGradesAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "ver-1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let catalog = try CurriculumCatalog.load()
        let entry = try XCTUnwrap(catalog.search("计算机科学与技术", cohort: "2024", college: "computer").first { $0.major.majorName == "计算机科学与技术" })
        try targetStore.save(cohort: entry.cohort, collegeId: entry.college.id, majorId: entry.major.majorId, directionCode: nil, account: account)
        XCTAssertEqual(targetStore.target?.majorId, entry.major.majorId)

        let restoredStore = CurriculumTargetStore(fileURL: targetURL)
        restoredStore.restore(account: account)
        XCTAssertEqual(restoredStore.target?.majorId, entry.major.majorId)

        let (detail, names) = try XCTUnwrap(catalog.detail(for: entry.major))
        let electives = try XCTUnwrap(catalog.electives(for: entry.cohort))
        let t1 = GradesTerm(year: "2024-2025", term: "1")
        let report = GradesReport(
            index: GradesIndex(terms: [t1], currentTerm: t1),
            terms: [
                GradesTermResult(
                    term: t1,
                    state: .loaded,
                    rows: [
                        GradesCourse(term: t1, ordinal: 0, name: "中国近现代史纲要", scoreText: "90", creditsText: "3", nature: "通识必修", examType: nil, band: .score90100, pendingReason: nil),
                        GradesCourse(term: t1, ordinal: 1, name: "未知自修课", scoreText: "85", creditsText: "2", nature: "任选", examType: nil, band: .score8089, pendingReason: nil),
                        GradesCourse(term: t1, ordinal: 2, name: "未通过课", scoreText: "45", creditsText: "2", nature: "必修", examType: nil, band: .scoreBelow60, pendingReason: nil),
                    ],
                    error: nil,
                    fetchedAtEpochMillis: KotlinLong(longLong: 1000)
                ),
            ]
        )
        let extracted = curriculumGrades(from: report)
        XCTAssertFalse(extracted.incomplete)
        let progress = calculateCurriculumProgress(
            major: entry.major,
            detail: detail,
            catalog: names,
            generalElectives: electives,
            directionCode: nil,
            grades: extracted.courses
        )
        XCTAssertFalse(progress.categories.isEmpty)
        let totalEarned = progress.categories.reduce(Decimal.zero) { $0 + $1.earned }
        XCTAssertEqual(totalEarned, Decimal(string: "3"))
        XCTAssertEqual(progress.review.map(\.name), ["未知自修课"])

        // Switching account hides old target
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u2", password: "p2"), version: "ver-2")
        account.restore()
        restoredStore.restore(account: account)
        XCTAssertNil(restoredStore.target)

        try targetStore.clearForAccountChange()
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
    }

    func testCurriculumProgressManualClassificationUpdatesCreditsAndDeduplicatesRetakes() {
        let major = makeMajor(
            majorName: "本研一体",
            additiveModules: [
                makeModule("本科阶段必修课程", minCredits: "137.5"),
                makeModule("本科阶段选修课程", minCredits: "23"),
            ]
        )
        let detail = CurriculumCatalog.Detail(majorId: "m", courseGroups: [])
        let management = CurriculumGrade(name: "管理学基础", credits: Decimal(string: "2"), nature: "任选", outcome: .passed)
        let managementKey = curriculumManualCourseKey(for: management)
        XCTAssertEqual(managementKey, curriculumManualCourseKey(for: CurriculumGrade(name: "管理学 基础", credits: Decimal(string: "2"), outcome: .passed)))
        XCTAssertEqual(
            curriculumManualCourseKey(for: CurriculumGrade(name: "数学（1）", credits: Decimal(string: "4"), outcome: .passed)),
            curriculumManualCourseKey(for: CurriculumGrade(name: "数学(1)", credits: Decimal(string: "4"), outcome: .passed))
        )

        let baseline = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil, grades: [management]
        )
        XCTAssertEqual(baseline.categories[0].key, "under_required")
        XCTAssertEqual(baseline.categories[1].key, "under_elective")
        XCTAssertEqual(baseline.categories[1].earned, .zero)
        XCTAssertEqual(baseline.categories[1].remaining, Decimal(string: "23"))
        XCTAssertEqual(baseline.review, [management])
        XCTAssertTrue(baseline.manualAssignments.isEmpty)

        // Assign to elective
        let assigned = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil,
            grades: [management],
            manualCategories: [managementKey: "under_elective"]
        )
        XCTAssertEqual(assigned.categories[1].earned, Decimal(string: "2"))
        XCTAssertEqual(assigned.categories[1].remaining, Decimal(string: "21"))
        XCTAssertTrue(assigned.review.isEmpty)
        XCTAssertEqual(assigned.manualAssignments, [
            CurriculumManualAssignment(
                courseKey: managementKey,
                name: "管理学基础",
                credits: Decimal(string: "2")!,
                categoryKey: "under_elective",
                categoryName: "本科阶段选修课程"
            )
        ])

        // Reassign to required
        let reassigned = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil,
            grades: [management],
            manualCategories: [managementKey: "under_required"]
        )
        XCTAssertEqual(reassigned.categories[0].earned, Decimal(string: "2"))
        XCTAssertEqual(reassigned.categories[0].remaining, Decimal(string: "135.5"))
        XCTAssertEqual(reassigned.categories[1].earned, .zero)
        XCTAssertEqual(reassigned.categories[1].remaining, Decimal(string: "23"))
        XCTAssertEqual(reassigned.manualAssignments.first?.categoryKey, "under_required")

        // Retake deduplication for .review rows
        let retake1 = CurriculumGrade(id: "r1", name: "高等数学", credits: Decimal(string: "5"), outcome: .review)
        let retake2 = CurriculumGrade(id: "r2", name: "高等数学", credits: Decimal(string: "5"), outcome: .review)
        let retakeKey = curriculumManualCourseKey(for: retake1)
        let withRetakes = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil,
            grades: [retake1, retake2],
            manualCategories: [retakeKey: "under_required"]
        )
        XCTAssertEqual(withRetakes.categories[0].earned, Decimal(string: "5"))
        XCTAssertTrue(withRetakes.review.isEmpty)
        XCTAssertEqual(withRetakes.manualAssignments.count, 1)
        XCTAssertEqual(withRetakes.manualAssignments.first?.credits, Decimal(string: "5"))

        // Zero / nil credits stay in review even with manual entry
        let zeroCredit = CurriculumGrade(id: "z", name: "零学分课", credits: .zero, outcome: .passed)
        let nilCredit = CurriculumGrade(id: "n", name: "无学分课", credits: nil, outcome: .review)
        let invalidResult = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil,
            grades: [zeroCredit, nilCredit],
            manualCategories: [
                curriculumManualCourseKey(for: zeroCredit): "under_elective",
                curriculumManualCourseKey(for: nilCredit): "under_elective",
            ]
        )
        XCTAssertEqual(invalidResult.review, [zeroCredit, nilCredit])
        XCTAssertTrue(invalidResult.manualAssignments.isEmpty)

        // Invalid/stale category key falls back to review
        let stale = calculateCurriculumProgress(
            major: major, detail: detail, catalog: nil, generalElectives: nil, directionCode: nil,
            grades: [management],
            manualCategories: [managementKey: "nonexistent_module"]
        )
        XCTAssertEqual(stale.review, [management])
        XCTAssertTrue(stale.manualAssignments.isEmpty)
    }

    func testCurriculumTargetStorePersistsManualCategoriesAcrossReloadAndAccountCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("target-manual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let targetURL = dir.appendingPathComponent("target-v1.json")

        let vault = TestGradesAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "ver-1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        // Backward compatibility: legacy JSON without manualCategories decodes as [:]
        let legacyJSON = #"{"cohort":"2024","collegeId":"cce","majorId":"m1","directionCode":null,"accountVersion":"ver-1"}"#
        try Data(legacyJSON.utf8).write(to: targetURL)
        let legacyStore = CurriculumTargetStore(fileURL: targetURL)
        legacyStore.restore(account: account)
        XCTAssertEqual(legacyStore.target?.manualCategories, [:])

        // Save manual category and reload from disk
        try legacyStore.setManualCategory("under_elective", for: "n:管理学基础")
        let reloaded = CurriculumTargetStore(fileURL: targetURL)
        reloaded.restore(account: account)
        XCTAssertEqual(reloaded.target?.manualCategories, ["n:管理学基础": "under_elective"])

        // Re-saving same major with a new direction preserves manualCategories
        try reloaded.save(cohort: "2024", collegeId: "cce", majorId: "m1", directionCode: "dir-A", account: account)
        XCTAssertEqual(reloaded.target?.directionCode, "dir-A")
        XCTAssertEqual(reloaded.target?.manualCategories, ["n:管理学基础": "under_elective"])

        // Updating and clearing single key + clearManualCategories persist
        try reloaded.setManualCategory("under_required", for: "n:管理学基础")
        try reloaded.setManualCategory("under_elective", for: "n:另一门课")
        let afterUpdate = CurriculumTargetStore(fileURL: targetURL)
        afterUpdate.restore(account: account)
        XCTAssertEqual(afterUpdate.target?.manualCategories, ["n:管理学基础": "under_required", "n:另一门课": "under_elective"])

        try afterUpdate.setManualCategory(nil, for: "n:管理学基础")
        XCTAssertEqual(afterUpdate.target?.manualCategories, ["n:另一门课": "under_elective"])

        try afterUpdate.clearManualCategories()
        let afterClear = CurriculumTargetStore(fileURL: targetURL)
        afterClear.restore(account: account)
        XCTAssertEqual(afterClear.target?.manualCategories, [:])

        // Saving a different major clears manualCategories
        try afterClear.setManualCategory("under_elective", for: "n:管理学基础")
        try afterClear.save(cohort: "2024", collegeId: "cce", majorId: "m2", directionCode: nil, account: account)
        XCTAssertEqual(afterClear.target?.manualCategories, [:])

        // Read-only / failing storage path throws .storage, sets storageIssue, keeps in-memory state intact
        let failingStore = CurriculumTargetStore(fileURL: targetURL)
        failingStore.restore(account: account)
        try failingStore.setManualCategory("under_elective", for: "n:管理学基础")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        XCTAssertThrowsError(try failingStore.setManualCategory("under_required", for: "n:另一门课")) { error in
            guard case CurriculumTargetError.storage = error else {
                return XCTFail("Expected CurriculumTargetError.storage, got \(error)")
            }
        }
        XCTAssertEqual(failingStore.target?.manualCategories, ["n:管理学基础": "under_elective"])
        XCTAssertNotNil(failingStore.storageIssue)

        // Restore write permission for account cleanup
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u2", password: "p2"), version: "ver-2")
        account.restore()
        failingStore.restore(account: account)
        XCTAssertNil(failingStore.target)

        try failingStore.clearForAccountChange()
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
    }

    func testBundledCombinedMajorManualClassificationEndToEnd() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bundled-manual-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let targetURL = dir.appendingPathComponent("target-v1.json")

        let vault = TestGradesAccountVault()
        vault.record = SchoolAccountRecord(credential: SchoolAccountCredential(username: "u1", password: "p1"), version: "ver-1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let catalog = try CurriculumCatalog.load()
        let entry = try XCTUnwrap(catalog.search("化学化工类本研一体班", cohort: "2024").first { $0.major.majorName == "化学化工类本研一体班" })
        let (detail, names) = try XCTUnwrap(catalog.detail(for: entry.major))
        let electives = try? catalog.electives(for: entry.cohort)

        let targetStore = CurriculumTargetStore(fileURL: targetURL)
        try targetStore.save(cohort: entry.cohort, collegeId: entry.college.id, majorId: entry.major.majorId, directionCode: nil, account: account)

        let t1 = GradesTerm(year: "2024-2025", term: "1")
        let report = GradesReport(
            index: GradesIndex(terms: [t1], currentTerm: t1),
            terms: [
                GradesTermResult(
                    term: t1,
                    state: .loaded,
                    rows: [
                        GradesCourse(term: t1, ordinal: 0, name: "管理学基础", scoreText: "88", creditsText: "2", nature: "任选", examType: nil, band: .score8089, pendingReason: nil),
                    ],
                    error: nil,
                    fetchedAtEpochMillis: KotlinLong(longLong: 1000)
                ),
            ]
        )
        let extracted = curriculumGrades(from: report)
        let before = calculateCurriculumProgress(
            major: entry.major, detail: detail, catalog: names, generalElectives: electives, directionCode: nil,
            grades: extracted.courses, manualCategories: targetStore.target?.manualCategories ?? [:]
        )
        XCTAssertEqual(before.review.map(\.name), ["管理学基础"])
        let electiveBefore = try XCTUnwrap(before.categories.first { $0.key == "under_elective" })

        let courseKey = curriculumManualCourseKey(for: try XCTUnwrap(before.review.first))
        try targetStore.setManualCategory("under_elective", for: courseKey)

        let reloaded = CurriculumTargetStore(fileURL: targetURL)
        reloaded.restore(account: account)
        let after = calculateCurriculumProgress(
            major: entry.major, detail: detail, catalog: names, generalElectives: electives, directionCode: nil,
            grades: extracted.courses, manualCategories: reloaded.target?.manualCategories ?? [:]
        )
        XCTAssertTrue(after.review.isEmpty)
        let electiveAfter = try XCTUnwrap(after.categories.first { $0.key == "under_elective" })
        XCTAssertEqual(electiveAfter.earned, electiveBefore.earned + Decimal(string: "2")!)
        if let beforeRem = electiveBefore.remaining, let afterRem = electiveAfter.remaining {
            XCTAssertEqual(afterRem, beforeRem - Decimal(string: "2")!)
        }
        XCTAssertEqual(after.manualAssignments.map(\.name), ["管理学基础"])
        XCTAssertEqual(after.manualAssignments.first?.categoryKey, "under_elective")
    }

    private func makeModule(_ name: String, minCredits: String? = nil) -> CurriculumCatalog.CreditModule {
        CurriculumCatalog.CreditModule(name: name, minCredits: minCredits, recommendedCredits: nil, note: nil)
    }

    private func makeMajor(
        majorId: String = "m",
        majorName: String = "测试专业",
        additiveModules: [CurriculumCatalog.CreditModule] = []
    ) -> CurriculumCatalog.Major {
        CurriculumCatalog.Major(
            majorId: majorId,
            majorName: majorName,
            majorCode: nil,
            programType: "普通本科",
            degreeType: nil,
            studyYears: nil,
            graduationMinCredits: nil,
            verificationStatus: "verified",
            verificationNote: nil,
            additiveModules: additiveModules,
            nonAdditiveStats: [],
            secondClassroom: nil,
            trackRules: [],
            notes: [],
            sourceId: "source",
            pdfPage: 1,
            detailRef: nil,
            detailStatus: nil
        )
    }
}

@MainActor
private final class MemoryKeyVault: GradesSnapshotKeyVault {
    var key: SymmetricKey? = SymmetricKey(size: .bits256)
    func readKey() throws -> SymmetricKey? { key }
    func writeKey(_ key: SymmetricKey) throws { self.key = key }
}

@MainActor
private final class TestGradesAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor
private final class StubGradesService: GradesService {
    var report: GradesReport
    var savedResult: Result<Void, PocketIssue> = .success(())
    init(report: GradesReport) { self.report = report }

    func begin() async -> Result<GradesAttempt, PocketIssue> {
        let web = SchoolLogin(
            url: URL(string: "https://fixture.invalid")!,
            allowsNavigation: { _ in false },
            isLandingPage: { _ in false },
            complete: { _, _ in .failure(.unexpected) },
            cancel: {}
        )
        let attempt = GradesAttempt(
            web: web,
            verify: { _, _ in .success(()) },
            sync: { _ in .success(self.report) },
            end: {},
            saved: { _, _ in self.savedResult }
        )
        return .success(attempt)
    }
}
