import XCTest
@testable import UPCPocket

@MainActor
private final class BalanceTestVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    init(username: String = "2207010101", version: String = "v1") {
        record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: username, password: "pw"),
            version: version
        )
    }
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}

@MainActor
private final class BalanceFakeTimetableService: TimetableService {
    let index = SchoolIndex(terms: [], currentTerm: nil, reportedWeek: nil)
    let week = SchoolWeek(selection: WeekSelection(term: TermID(year: "2025-2026", term: "1"), number: 1), days: [], courses: [], fetchedAt: Date())
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> { .success(index) }
    func cachedWeek(_: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .success(week) }
    func cachedWeek(on _: String) async -> Result<SchoolWeek, PocketIssue> { .success(week) }
    func syncWeek(_: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .success(week) }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> { .failure(.unexpected) }
    func signOut() async -> Result<Void, PocketIssue> { .success(()) }
    func time(for _: Int) -> BellTime? { nil }
}

@MainActor
private final class FakeCardBalanceService: CardBalanceService {
    var validStudentId = true
    var cachedResult: Result<CardBalancePayload, PocketIssue> = .failure(.cacheMissing)
    var refreshResult: Result<CardBalancePayload, PocketIssue> = .failure(.network)
    var clearResult: Result<Void, PocketIssue> = .success(())
    var cacheContinuation: CheckedContinuation<Result<CardBalancePayload, PocketIssue>, Never>?
    var delayCache = false
    var refreshContinuation: CheckedContinuation<Result<CardBalancePayload, PocketIssue>, Never>?
    var clearCount = 0

    func isValidStudentId(_ value: String) -> Bool {
        validStudentId && value.count >= 6
    }

    func cached(accountVersion _: String, studentId _: String) async -> Result<CardBalancePayload, PocketIssue> {
        if delayCache {
            return await withCheckedContinuation { cacheContinuation = $0 }
        }
        return cachedResult
    }

    func refresh(
        accountVersion _: String,
        studentId _: String,
        authorization _: SchoolAccountAuthorizationToken
    ) async -> Result<CardBalancePayload, PocketIssue> {
        if let _ = refreshContinuation { return .failure(.unexpected) }
        return refreshResult
    }

    func clear() async -> Result<Void, PocketIssue> {
        clearCount += 1
        return clearResult
    }
}

@MainActor
private final class DelayedRefreshCardBalanceService: CardBalanceService {
    var pending: CheckedContinuation<Result<CardBalancePayload, PocketIssue>, Never>?
    func isValidStudentId(_: String) -> Bool { true }
    func cached(accountVersion _: String, studentId _: String) async -> Result<CardBalancePayload, PocketIssue> {
        .failure(.cacheMissing)
    }
    func refresh(
        accountVersion _: String,
        studentId _: String,
        authorization _: SchoolAccountAuthorizationToken
    ) async -> Result<CardBalancePayload, PocketIssue> {
        await withCheckedContinuation { pending = $0 }
    }
    func clear() async -> Result<Void, PocketIssue> { .success(()) }
}

@MainActor
final class CardBalanceTests: XCTestCase {
    private func samplePayload(now: Date = .now) -> CardBalancePayload {
        let old = now.addingTimeInterval(-40 * 86_400)
        let recent = now.addingTimeInterval(-2 * 86_400)
        return CardBalancePayload(
            snapshot: CardBalanceDisplay(
                balanceCents: 3550,
                transitionCents: 1000,
                totalCents: 4550,
                balanceText: "35.50",
                transitionText: "10.00",
                totalBalanceText: "45.50",
                fetchedAt: recent
            ),
            history: [
                CardBalanceSampleItem(
                    epochMillis: Int64(old.timeIntervalSince1970 * 1000),
                    fetchedAt: old,
                    balanceCents: 5000,
                    transitionCents: 0,
                    totalCents: 5000,
                    totalBalanceText: "50.00"
                ),
                CardBalanceSampleItem(
                    epochMillis: Int64(recent.timeIntervalSince1970 * 1000),
                    fetchedAt: recent,
                    balanceCents: 3550,
                    transitionCents: 1000,
                    totalCents: 4550,
                    totalBalanceText: "45.50"
                ),
            ]
        )
    }

    func testHomeCacheLoadingMissingFailureAndOldReadAfterClear() async {
        let account = SchoolAccountModel(vault: BalanceTestVault())
        account.restore()
        let service = FakeCardBalanceService()
        let model = CardBalanceModel(service: service)
        service.delayCache = true
        let load = Task { await model.restore(account: account) }
        while service.cacheContinuation == nil { await Task.yield() }
        XCTAssertEqual(model.homeCacheDetail, "读取中…")
        await model.clear()
        service.cacheContinuation?.resume(returning: .success(samplePayload()))
        await load.value
        XCTAssertEqual(model.homeCacheDetail, "尚未同步")
        XCTAssertNil(model.snapshot)

        service.delayCache = false
        await model.restore(account: account)
        XCTAssertEqual(model.homeCacheDetail, "尚未同步")
        service.cachedResult = .failure(.storage)
        await model.restore(account: account)
        XCTAssertEqual(model.homeCacheDetail, "余额缓存读取失败")
        service.cachedResult = .success(samplePayload())
        await model.restore(account: account)
        XCTAssertEqual(model.homeCacheDetail, "最近同步快照")
    }

    func testRestoreRefreshRangeFilterAndInvalidStudentId() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let vault = BalanceTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let service = FakeCardBalanceService()
        let model = CardBalanceModel(service: service)
        await model.restore(account: account)
        XCTAssertEqual(model.gate, .ready)
        XCTAssertEqual(model.formattedTotalOrDash, "--")

        service.refreshResult = .success(samplePayload(now: now))
        await model.refresh(account: account)
        XCTAssertEqual(model.formattedTotalOrDash, "¥45.50")
        XCTAssertEqual(model.filteredHistory(for: .week, now: now).count, 1)
        XCTAssertEqual(model.filteredHistory(for: .month, now: now).count, 1)
        XCTAssertEqual(model.filteredHistory(for: .quarter, now: now).count, 2)
        XCTAssertEqual(model.filteredHistory(for: .all, now: now).count, 2)

        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "bad", password: "pw"),
            version: "v2"
        )
        account.restore()
        await model.restore(account: account)
        XCTAssertEqual(model.gate, .invalidStudentID)
        XCTAssertNil(model.snapshot)
        XCTAssertTrue(model.history.isEmpty)
    }

    func testAccountChangeDiscardsDelayedRefreshResult() async {
        let vault = BalanceTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()

        let service = DelayedRefreshCardBalanceService()
        let model = CardBalanceModel(service: service)
        let task = Task { await model.refresh(account: account) }
        while service.pending == nil { await Task.yield() }

        vault.record = SchoolAccountRecord(
            credential: SchoolAccountCredential(username: "2207010202", password: "pw"),
            version: "v2"
        )
        account.restore()
        service.pending?.resume(returning: .success(samplePayload()))
        await task.value
        XCTAssertNil(model.snapshot)
        XCTAssertNotNil(model.issue)
    }

    func testAccountChangeClearsBalanceAndAbortsCommitIfCleanupFails() async throws {
        let vault = BalanceTestVault(username: "2207010101", version: "v1")
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let timetable = TimetableModel(service: BalanceFakeTimetableService())
        let service = FakeCardBalanceService()
        let balance = CardBalanceModel(service: service)
        account.onAccountCleanup = { try await balance.clearForAccountChange() }

        service.clearResult = .failure(.storage)
        do {
            try await account.save(username: "2207010202", password: "p2", confirmation: "p2", timetable: timetable)
            XCTFail("清理失败时不得提交换号")
        } catch SchoolAccountError.cleanup {
            XCTAssertEqual(vault.record?.credential.username, "2207010101")
        }

        service.clearResult = .success(())
        try await account.save(username: "2207010202", password: "p2", confirmation: "p2", timetable: timetable)
        XCTAssertEqual(vault.record?.credential.username, "2207010202")
        XCTAssertGreaterThanOrEqual(service.clearCount, 2)

        try await account.delete(timetable: timetable)
        XCTAssertNil(vault.record)
    }
}
