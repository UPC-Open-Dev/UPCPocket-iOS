import Foundation
import XCTest
@testable import UPCPocket

@MainActor
final class HomeworkIntegrationTests: XCTestCase {
    private func tempFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("homework-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("learning-assignments-v1.json")
    }

    func testURLValidationMatchesAllowedDomainsAndHTTPSOnly() {
        XCTAssertNotNil(validatedAssignmentURL(platform: .ketangpai, raw: "https://www.ketangpai.com/course/1"))
        XCTAssertNotNil(validatedAssignmentURL(platform: .xuexitong, raw: "https://mooc1.chaoxing.com/work"))
        XCTAssertNotNil(validatedAssignmentURL(platform: .yuketang, raw: "https://pro.yuketang.cn/v2/web"))

        XCTAssertNil(validatedAssignmentURL(platform: .ketangpai, raw: "http://www.ketangpai.com/"))
        XCTAssertNil(validatedAssignmentURL(platform: .ketangpai, raw: "https://evil.example/ketangpai.com"))
        XCTAssertNil(validatedAssignmentURL(platform: .xuexitong, raw: "https://www.yuketang.cn/web"))
        XCTAssertNil(validatedAssignmentURL(platform: .yuketang, raw: "https://user:pass@www.yuketang.cn/"))
    }

    func testStorePersistenceSortingFilteringAndUndo() throws {
        let url = tempFileURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LearningAssignmentStore(fileURL: url)
        store.restore()
        XCTAssertTrue(store.hasRestored)
        XCTAssertTrue(store.assignments.isEmpty)

        let dec27 = ISO8601DateFormatter().date(from: "2026-12-27T12:00:00Z")! // 20:00 +08
        let dec26 = ISO8601DateFormatter().date(from: "2026-12-26T12:00:00Z")!

        guard case .failure(.invalidURL) = store.save(
            platform: .ketangpai, title: "坏链接", course: "高数", dueAt: dec27, sourceUrlRaw: "http://bad.example"
        ) else {
            return XCTFail("Expected invalidURL")
        }

        guard case .success(let hw1) = store.save(
            platform: .ketangpai, title: "习题三", course: "高等数学", dueAt: dec27, sourceUrlRaw: "https://www.ketangpai.com/hw/3"
        ) else { return XCTFail("Save failed") }
        guard case .success(let hw2) = store.save(
            platform: .xuexitong, title: "实验报告", course: "大学物理", dueAt: dec26, sourceUrlRaw: ""
        ) else { return XCTFail("Save failed") }

        let reloaded = LearningAssignmentStore(fileURL: url)
        reloaded.restore()
        XCTAssertEqual(reloaded.assignments.count, 2)
        XCTAssertEqual(reloaded.pendingItems.map(\.id), [hw2.id, hw1.id])
        XCTAssertEqual(reloaded.itemsDue(on: "2026-12-27").map(\.id), [hw1.id])
        XCTAssertEqual(reloaded.overdueItems(before: "2026-12-27").map(\.id), [hw2.id])

        reloaded.toggleCompleted(id: hw2.id)
        XCTAssertEqual(reloaded.overdueItems(before: "2026-12-27"), [])
        XCTAssertEqual(reloaded.completedItems.map(\.id), [hw2.id])

        let deleted = try XCTUnwrap(reloaded.deleteWithUndo(id: hw1.id))
        XCTAssertEqual(reloaded.pendingItems, [])
        XCTAssertTrue(reloaded.restoreDeleted(deleted))
        XCTAssertEqual(reloaded.pendingItems.map(\.id), [hw1.id])
    }

    func testResolveRealCurrentTermHandlesInTermVacationAndPastTerms() {
        let terms = BuiltInTimetableTerms.defaultTerms
        XCTAssertEqual(resolveRealCurrentTerm(today: "2026-12-27", terms: terms)?.id.term, "1")
        XCTAssertEqual(resolveRealCurrentTerm(today: "2027-02-01", terms: terms)?.id.term, "2")
        XCTAssertEqual(resolveRealCurrentTerm(today: "2027-08-10", terms: terms)?.id.term, "3")
    }
}
