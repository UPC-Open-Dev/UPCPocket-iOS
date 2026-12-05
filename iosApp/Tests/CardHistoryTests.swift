import XCTest
@testable import UPCPocket

@MainActor final class CardHistoryTests: XCTestCase {
    func testSavedLoginEmptyAndExplicitFailure() async {
        let service = CardHistoryFake(), model = CardHistoryModel(service: service), account = account()
        await model.sync(account: account)
        XCTAssertEqual(model.visibleItems, [])
        XCTAssertNil(model.visibleWeb)
        XCTAssertEqual(service.savedCount, 1)
        service.savedResult = .failure(.network)
        await model.sync(account: account)
        XCTAssertNil(model.visibleItems)
        XCTAssertEqual(model.issue, .network)
        XCTAssertEqual(service.cancelCount, 2)
    }

    func testChallengeSameAttemptAndStaleCallbackCannotContinue() async throws {
        let service = CardHistoryFake(), model = CardHistoryModel(service: service), account = account()
        service.savedResult = .failure(.authRequired)
        await model.sync(account: account)
        let old = try XCTUnwrap(model.visibleWeb)
        model.clear()
        await model.sync(account: account)
        let current = try XCTUnwrap(model.visibleWeb)
        await model.officialResult("https://card.invalid/plat", webAttempt: old)
        XCTAssertEqual(service.officialCount, 0)
        await model.officialResult("https://card.invalid/not-allowed", webAttempt: current)
        XCTAssertEqual(service.officialCount, 0)
        await model.officialResult("https://card.invalid/plat", webAttempt: current)
        XCTAssertEqual(service.officialCount, 1)
        XCTAssertEqual(model.visibleItems, [])
        await model.officialResult("https://card.invalid/plat", webAttempt: current)
        XCTAssertEqual(service.officialCount, 1)
    }

    func testUnavailableChallengeClosesAttempt() async {
        let service = CardHistoryFake(), model = CardHistoryModel(service: service), account = account()
        service.savedResult = .failure(.authRequired)
        service.canContinue = false
        await model.sync(account: account)
        XCTAssertNil(model.visibleWeb)
        XCTAssertEqual(model.issue, .authRequired)
        XCTAssertEqual(service.cancelCount, 1)
    }

    func testFrameAndMethodPolicyRejectsSubframeAndPost() {
        XCTAssertTrue(CardHistoryWebPolicy.isMainFrameGET(method: "GET", sourceMain: true, targetMain: true))
        XCTAssertFalse(CardHistoryWebPolicy.isMainFrameGET(method: "GET", sourceMain: false, targetMain: true))
        XCTAssertFalse(CardHistoryWebPolicy.isMainFrameGET(method: "GET", sourceMain: true, targetMain: false))
        XCTAssertFalse(CardHistoryWebPolicy.isMainFrameGET(method: "POST", sourceMain: true, targetMain: true))
    }

    func testClearAndAccountChangeDiscardLateResults() async {
        for changed in [false, true] {
            let vault = CardHistoryVault(), account = SchoolAccountModel(vault: vault)
            account.restore()
            let service = CardHistoryFake(), model = CardHistoryModel(service: service)
            service.delaySaved = true
            let work = Task { await model.sync(account: account) }
            while service.pending == nil { await Task.yield() }
            if changed { vault.version = "v2"; account.restore() } else { model.clear() }
            service.pending?.resume(returning: .success([CardHistoryItem(id: "fixture", merchant: "fixture", time: "fixture", category: "fixture", amountFen: -123)]))
            await work.value
            XCTAssertNil(model.visibleItems)
            XCTAssertNil(model.visibleWeb)
            model.clear()
            XCTAssertEqual(service.cancelCount, 1)
        }
    }

    func testSignedIntegerAmounts() {
        func amount(_ value: Int64) -> String {
            CardHistoryItem(id: "fixture", merchant: "fixture", time: "fixture", category: "fixture", amountFen: value).amount
        }
        XCTAssertEqual(amount(-123), "−1.23")
        XCTAssertEqual(amount(5), "+0.05")
        XCTAssertEqual(amount(0), "+0.00")
        XCTAssertEqual(amount(Int64.min), "−92233720368547758.08")
    }

    private func account() -> SchoolAccountModel {
        let account = SchoolAccountModel(vault: CardHistoryVault()); account.restore(); return account
    }
}

@MainActor private final class CardHistoryVault: SchoolAccountVault {
    var version = "v1"
    func read() throws -> SchoolAccountRecord? {
        SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: version)
    }
    func write(_ record: SchoolAccountRecord) throws { }
    func delete() throws { }
}
@MainActor private final class CardHistoryFake: CardHistoryService {
    var savedResult: Result<[CardHistoryItem], PocketIssue> = .success([])
    var canContinue = true
    var delaySaved = false
    var savedCount = 0, officialCount = 0, cancelCount = 0
    var pending: CheckedContinuation<Result<[CardHistoryItem], PocketIssue>, Never>?
    func begin() async -> Result<CardHistoryAttempt, PocketIssue> {
        .success(CardHistoryAttempt(url: URL(string: "https://card.invalid/login")!,
            allows: { _, _, _ in true },
            isResult: { url, method, main in url == "https://card.invalid/plat" && main && method == "GET" },
            upgrade: { _, _, _ in nil }, saved: { _, _ in
                self.savedCount += 1
                if self.delaySaved { return await withCheckedContinuation { self.pending = $0 } }
                return self.savedResult
            }, official: { _, _ in self.officialCount += 1; return .success([]) },
            canContinueOfficial: { self.canContinue }, cancel: { self.cancelCount += 1 }, end: {}))
    }
}
