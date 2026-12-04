import XCTest
@testable import UPCPocket

final class CurriculumCatalogTests: XCTestCase {
    func testBundledCohortsAndAutomationPlan() throws {
        let catalog = try CurriculumCatalog.load()
        XCTAssertEqual(Set(catalog.index.cohorts.map(\.id)), ["2025", "2026"])
        XCTAssertEqual(catalog.entries.count, 139)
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
}
