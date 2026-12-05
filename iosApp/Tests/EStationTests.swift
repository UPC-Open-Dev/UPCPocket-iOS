import XCTest
@testable import UPCPocket

@MainActor
final class EStationTests: XCTestCase {
    func testEntrySearchAndPin() throws {
        let suite = "EStationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = ServiceDirectory(defaults: defaults)
        XCTAssertEqual(directory.pinned.map(\.id), ["classrooms", "directory", "calendar", "library"])
        let item = try XCTUnwrap(directory.filtered(category: .campus, query: "e站通").first)
        XCTAssertEqual(item.id, "estation")
        guard case .eStation = item.route else { return XCTFail("应打开原生目录") }
        directory.togglePin(item)
        XCTAssertTrue(directory.pinned.contains { $0.id == "estation" })
    }

    func testEmptySearchPaginationAndRefreshFailure() async {
        let service = FakeStationService()
        let model = EStationModel(service: service)
        await model.load()
        XCTAssertEqual(model.page?.total, 25)
        XCTAssertEqual(model.page?.items.count, 20)
        model.search("合成")
        model.search("合成", page: 2)
        XCTAssertEqual(model.page?.items.count, 5)
        model.search("不存在")
        XCTAssertEqual(model.page?.items.count, 0)
        XCTAssertEqual(model.keyword, "不存在")
        service.failure = true
        await model.load()
        XCTAssertNotNil(model.catalogIssue)
        XCTAssertEqual(model.keyword, "不存在")
        XCTAssertEqual(model.page?.items.count, 0)
        service.failure = false
        service.catalog.rows = []
        model.search("")
        await model.load()
        XCTAssertEqual(model.page?.total, 0)
        XCTAssertNil(model.catalogIssue)
    }

    func testRefreshPreservesAndClampsPageAndNewSearchResets() async {
        let service = FakeStationService()
        service.catalog.rows = (0..<45).map {
            StationItem(id: Int32($0), name: "合成\($0)", department: "部门",
                        access: "GUIDE_ONLY", ambiguous: false)
        }
        let model = EStationModel(service: service)
        await model.load()
        model.search("合成", page: 1)
        model.search("合成", page: 3)
        XCTAssertEqual(model.page?.page, 3)
        await model.load()
        XCTAssertEqual(model.page?.page, 3)
        XCTAssertEqual(model.page?.items.count, 5)
        service.catalog.rows = Array(service.catalog.rows.prefix(25))
        await model.load()
        XCTAssertEqual(model.page?.page, 2)
        XCTAssertEqual(model.page?.items.count, 5)
        service.failure = true
        await model.load()
        XCTAssertEqual(model.page?.page, 2)
        XCTAssertEqual(model.keyword, "合成")
        XCTAssertNotNil(model.catalogIssue)
        model.search("部门", page: 2)
        XCTAssertEqual(model.page?.page, 1)
        XCTAssertEqual(model.keyword, "部门")
        service.failure = false
        service.catalog.rows = []
        await model.load()
        XCTAssertEqual(model.page?.page, 1)
        XCTAssertEqual(model.page?.total, 0)
    }

    func testRefreshUsesCurrentSelectionWhenResponseArrives() async {
        let service = FakeStationService()
        service.catalog.rows = (0..<45).map {
            StationItem(id: Int32($0), name: "合成\($0)", department: "部门",
                        access: "GUIDE_ONLY", ambiguous: false)
        }
        let model = EStationModel(service: service)
        await model.load()
        service.delay = true
        let refresh = Task { await model.load() }
        while service.continuation == nil { await Task.yield() }
        model.search("合成")
        model.search("合成", page: 3)
        service.continuation?.resume(returning: .success(service.catalog))
        await refresh.value
        XCTAssertEqual(model.keyword, "合成")
        XCTAssertEqual(model.page?.page, 3)
    }

    func testInitialFailureRetryAndGuideFailure() async throws {
        let service = FakeStationService()
        service.failure = true
        let model = EStationModel(service: service)
        await model.load()
        XCTAssertNil(model.page)
        XCTAssertNotNil(model.catalogIssue)
        service.failure = false
        await model.load()
        XCTAssertNotNil(model.page)
        XCTAssertNil(model.catalogIssue)
        let item = try XCTUnwrap(model.page?.items.first)
        let task = Task { await model.open(item) }
        while service.catalog.requests[item.id] == nil { await Task.yield() }
        service.catalog.requests[item.id]?.resume(returning: .failure(.network))
        await task.value
        XCTAssertNotNil(model.guideIssue)
        XCTAssertNil(model.guide)
    }

    func testLateGuideCannotReplaceNewSelectionOrPublishAfterClose() async throws {
        let service = FakeStationService()
        let model = EStationModel(service: service)
        await model.load()
        let first = try XCTUnwrap(model.page?.items.first)
        let second = try XCTUnwrap(model.page?.items.dropFirst().first)
        let a = Task { await model.open(first) }
        while service.catalog.requests[first.id] == nil { await Task.yield() }
        let b = Task { await model.open(second) }
        while service.catalog.requests[second.id] == nil { await Task.yield() }
        service.catalog.requests[first.id]?.resume(returning: .success(fixtureGuide("旧指南")))
        await a.value
        XCTAssertNil(model.guide)
        service.catalog.requests[second.id]?.resume(returning: .success(fixtureGuide("新指南")))
        await b.value
        XCTAssertEqual(model.guide?.title, "新指南")
        service.catalog.requests[first.id] = nil
        let c = Task { await model.open(first) }
        while service.catalog.requests[first.id] == nil { await Task.yield() }
        model.closeGuide()
        service.catalog.requests[first.id]?.resume(returning: .success(fixtureGuide("迟到指南")))
        await c.value
        XCTAssertNil(model.guide)
        XCTAssertNil(model.selected)
    }

    func testOldRowCannotOpenNewSnapshotAndRetryUsesOriginal() async throws {
        let service = FakeStationService()
        let model = EStationModel(service: service)
        await model.load()
        let oldCatalog = service.catalog
        let oldItem = try XCTUnwrap(model.page?.items.first)
        let first = Task { await model.open(oldItem) }
        while oldCatalog.requests[oldItem.id] == nil { await Task.yield() }
        oldCatalog.requests[oldItem.id]?.resume(returning: .failure(.network))
        await first.value
        oldCatalog.requests[oldItem.id] = nil
        let replacement = FakeStationCatalog()
        replacement.rows = [StationItem(id: oldItem.id, name: "不同事项", department: nil,
                                        access: "GUIDE_ONLY", ambiguous: false)]
        service.catalog = replacement
        await model.load()
        await model.open(oldItem)
        XCTAssertNil(replacement.requests[oldItem.id])
        let retry = Task { await model.retryGuide() }
        while oldCatalog.requests[oldItem.id] == nil { await Task.yield() }
        XCTAssertNil(replacement.requests[oldItem.id])
        oldCatalog.requests[oldItem.id]?.resume(returning: .success(fixtureGuide("原事项")))
        await retry.value
        XCTAssertEqual(model.guide?.title, "原事项")
        model.closeGuide()
        let current = try XCTUnwrap(model.page?.items.first)
        let openNew = Task { await model.open(current) }
        while replacement.requests[current.id] == nil { await Task.yield() }
        replacement.requests[current.id]?.resume(returning: .success(fixtureGuide("不同事项")))
        await openNew.value
        XCTAssertEqual(model.guide?.title, "不同事项")
    }

    func testSearchErrorIsSeparateFromRefreshFailure() async {
        let service = FakeStationService()
        let model = EStationModel(service: service)
        await model.load()
        service.failure = true
        await model.load()
        XCTAssertNotNil(model.catalogIssue)
        service.catalog.searchFailure = true
        model.search("过长")
        XCTAssertEqual(model.searchIssue, .invalidInput)
        XCTAssertNotNil(model.catalogIssue)
        service.catalog.searchFailure = false
        model.search("合成")
        XCTAssertNil(model.searchIssue)
        XCTAssertNotNil(model.catalogIssue)
    }

    func testSearchDuringInitialLoadKeepsLatestValidKeyword() async {
        let service = FakeStationService()
        service.delay = true
        let model = EStationModel(service: service)
        let task = Task { await model.load() }
        while service.continuation == nil { await Task.yield() }
        model.search("不存在")
        XCTAssertEqual(model.keyword, "不存在")
        model.search(String(repeating: "😀", count: 41))
        XCTAssertEqual(model.keyword, "不存在")
        XCTAssertEqual(model.searchIssue, .invalidInput)
        service.continuation?.resume(returning: .success(service.catalog))
        await task.value
        XCTAssertEqual(model.keyword, "不存在")
        XCTAssertEqual(model.page?.items.count, 0)
        XCTAssertEqual(model.searchIssue, .invalidInput)
        model.search("合成")
        XCTAssertNil(model.searchIssue)
        XCTAssertEqual(model.page?.items.count, 20)
    }

    func testSearchAfterInitialFailureIsUsedOnRetry() async {
        let service = FakeStationService()
        service.failure = true
        let model = EStationModel(service: service)
        await model.load()
        XCTAssertNil(model.page)
        model.search("合成部门")
        XCTAssertEqual(model.keyword, "合成部门")
        service.failure = false
        await model.load()
        XCTAssertEqual(model.page?.total, 25)
        XCTAssertEqual(model.keyword, "合成部门")
        XCTAssertNil(model.catalogIssue)
    }

    func testLeaveRejectsDelayedCatalog() async {
        let service = FakeStationService()
        service.delay = true
        let model = EStationModel(service: service)
        let task = Task { await model.load() }
        while service.continuation == nil { await Task.yield() }
        model.leave()
        service.continuation?.resume(returning: .success(service.catalog))
        await task.value
        XCTAssertNil(model.page)
        XCTAssertFalse(model.loading)
    }

    private func fixtureGuide(_ title: String) -> StationGuide {
        StationGuide(title: title, department: nil, summary: "合成", summaryTruncated: false, place: nil, times: nil, chargeType: nil, charge: nil, formCount: nil, startNodes: [], access: "GUIDE_ONLY", externalHost: nil, materialsState: "EMPTY", materials: [], materialsTruncated: false, ambiguous: false)
    }
}

@MainActor private final class FakeStationService: StationService {
    var catalog = FakeStationCatalog()
    var failure = false
    var delay = false
    var continuation: CheckedContinuation<Result<any StationCatalog, PocketIssue>, Never>?
    var officialURL = URL(string: "https://fixture.invalid")!
    func loadCatalog() async -> Result<any StationCatalog, PocketIssue> {
        if delay { return await withCheckedContinuation { continuation = $0 } }
        return failure ? .failure(.network) : .success(catalog)
    }
}
@MainActor private final class FakeStationCatalog: StationCatalog {
    var rows: [StationItem] = (0..<25).map { StationItem(id: Int32($0), name: "合成\($0)", department: "合成部门", access: "GUIDE_ONLY", ambiguous: false) }
    var searchFailure = false
    var requests: [Int32: CheckedContinuation<Result<StationGuide, PocketIssue>, Never>] = [:]
    func search(keyword: String, page: Int) -> Result<StationPage, PocketIssue> {
        if searchFailure { return .failure(.invalidInput) }
        let filtered = rows.filter { keyword.isEmpty || $0.name.contains(keyword) || ($0.department?.contains(keyword) ?? false) }
        let start = min((page - 1) * 20, filtered.count), end = min(start + 20, filtered.count)
        return .success(StationPage(items: Array(filtered[start..<end]), total: filtered.count, page: page, hasMore: end < filtered.count))
    }
    func guide(id: Int32) async -> Result<StationGuide, PocketIssue> {
        await withCheckedContinuation { requests[id] = $0 }
    }
}
