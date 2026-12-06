import XCTest
@testable import UPCPocket

@MainActor
final class AccountCleanupCoordinatorTests: XCTestCase {
    func testCoordinatorRunsAllCleanupStepsInOrder() async throws {
        var events: [String] = []
        let coordinator = AccountCleanupCoordinator(
            signOutChaoxing: { events.append("chaoxing") },
            clearCardBalance: { events.append("cardBalance") },
            clearGrades: { events.append("grades") },
            clearCurriculumTarget: { events.append("curriculum") },
            clearWidgetBridge: { events.append("widget") },
            clearCardBalanceWidget: { events.append("cardWidget") },
            clearDiagnostics: { events.append("diagnostics") }
        )

        try await coordinator.run()
        XCTAssertEqual(events, ["chaoxing", "cardBalance", "grades", "curriculum", "widget", "cardWidget", "diagnostics"])
    }

    func testCoordinatorPropagatesFailureAndStopsRemainingSteps() async {
        var events: [String] = []
        let coordinator = AccountCleanupCoordinator(
            signOutChaoxing: { events.append("chaoxing") },
            clearCardBalance: { events.append("cardBalance") },
            clearGrades: { throw SchoolAccountError.cleanup },
            clearCurriculumTarget: { events.append("curriculum") },
            clearWidgetBridge: { events.append("widget") },
            clearCardBalanceWidget: { events.append("cardWidget") },
            clearDiagnostics: { events.append("diagnostics") }
        )

        do {
            try await coordinator.run()
            XCTFail("Expected SchoolAccountError.cleanup")
        } catch SchoolAccountError.cleanup {
            XCTAssertEqual(events, ["chaoxing", "cardBalance"])
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCampusDeepLinkParsing() throws {
        let fixedNow = try XCTUnwrap(CampusClock.date("2026-10-12"))

        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://timetable?day=2026-10-15")!, now: fixedNow),
            .timetable(day: "2026-10-15")
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://timetable?day=not-a-date")!, now: fixedNow),
            .timetable(day: "2026-10-12")
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "UPCPOCKET://ACCOUNT")!, now: fixedNow),
            .account
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://card")!, now: fixedNow),
            .cardBalance
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://power")!, now: fixedNow),
            .power
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://todo")!, now: fixedNow),
            .todo(.list)
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://todo?action=create")!, now: fixedNow),
            .todo(.create)
        )
        let sampleTaskID = UUID()
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://todo?id=\(sampleTaskID.uuidString)")!, now: fixedNow),
            .todo(.item(sampleTaskID))
        )
        XCTAssertEqual(
            CampusDeepLink.parse(URL(string: "upcpocket://todo?id=not-a-uuid")!, now: fixedNow),
            .todo(.list)
        )
        XCTAssertNil(CampusDeepLink.parse(URL(string: "https://upc.edu.cn/timetable")!, now: fixedNow))
        XCTAssertNil(CampusDeepLink.parse(URL(string: "upcpocket://unknown")!, now: fixedNow))
    }
}
