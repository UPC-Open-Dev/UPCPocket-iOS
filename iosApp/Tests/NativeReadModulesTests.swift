import XCTest
@testable import UPCPocket

@MainActor final class NativeReadModulesTests: XCTestCase {
    func testExamMappingPreservesCampusSeatAndTicket() {
        let row = ExamRow.make(id: "1", title: "课程", time: "时间", location: "考场",
                               campus: "唐岛湾", examCampus: "古镇口", session: "期末", courseCode: "C01",
                               teacher: "教师", seat: " 03 ", ticket: "00017", remark: " ")
        XCTAssertEqual(row.details.first { $0.label == "校区" }?.value, "唐岛湾")
        XCTAssertEqual(row.details.first { $0.label == "考试校区" }?.value, "古镇口")
        XCTAssertEqual(row.details.first { $0.label == "座位号" }?.value, "03")
        XCTAssertEqual(row.details.first { $0.label == "准考证号" }?.value, "00017")
        XCTAssertFalse(row.details.contains { $0.label == "备注" })
    }

    func testActivityFieldsAreVisibleAndContactsExcluded() async {
        let list = ActivityField.visible(["活动时间": "周三", "地点": "图书馆", "学时": "2", "联系人": "fixture"], detail: false)
        let detail = ActivityField.visible(["活动地点": "报告厅", "学分": "1", "联系电话": "fixture"], detail: true)
        XCTAssertEqual(list.map(\.label), ["活动时间", "地点", "学时"])
        XCTAssertEqual(detail.map(\.label), ["活动地点", "学分"])
        let row = ActivityRow(id: "fixture", title: "活动", fields: list)
        let service = ActivityFake(), model = ShiguangModel(service: service)
        service.auth = .success(ActivityPage(rows: [row], next: nil))
        service.detailResult = .success(ActivityDetail(title: "活动", text: "说明", fields: detail))
        await model.sync(account: account())
        XCTAssertEqual(model.visibleItems?.first?.fields, list)
        await model.open(row)
        XCTAssertEqual(model.visibleDetail?.fields, detail)
    }

    func testFailedSearchResyncClearsVisibleKeywordAndPagesDefault() async {
        let service = ActivityFake(), model = ShiguangModel(service: service), account = account()
        service.auth = .success(ActivityPage(rows: [], next: 2))
        await model.sync(account: account)
        model.keyword = "篮球"
        service.pageResult = .failure(.network)
        await model.load(page: 1, keyword: model.keyword)
        XCTAssertEqual(model.issue, .network)
        await model.sync(account: account)
        XCTAssertEqual(model.keyword, "")
        XCTAssertEqual(model.selectedKeyword, "")
        XCTAssertEqual(model.next, 2)
        service.pageResult = .success(ActivityPage(rows: [], next: nil))
        await model.load(page: 2, keyword: model.selectedKeyword)
        XCTAssertEqual(service.lastPageKeyword, "")
    }
    func testExamSuccessEmptyAndFailure() async {
        let service = ExamFake(), model = JwxtExamsModel(service: service)
        await model.sync(account: account())
        XCTAssertNotNil(model.visibleOptions)
        await model.query()
        XCTAssertEqual(model.visibleRows, [])
        service.queryResult = .failure(.network)
        await model.query()
        XCTAssertNil(model.visibleRows)
        XCTAssertEqual(model.issue, .network)
        model.clear()
        XCTAssertEqual(service.cancelCount, 1)
    }
    func testExamClearDiscardsLateResult() async {
        let service = ExamFake(), model = JwxtExamsModel(service: service)
        service.delay = true
        let work = Task { await model.sync(account: account()) }
        while service.pending == nil { await Task.yield() }
        model.clear()
        service.pending?.resume(returning: .success(service.options))
        await work.value
        XCTAssertNil(model.visibleOptions)
        XCTAssertEqual(service.cancelCount, 1)
    }
    func testActivityChallengeSameAttemptAndOldCallbackRejected() async throws {
        let service = ActivityFake(), model = ShiguangModel(service: service)
        service.auth = .failure(.authRequired)
        let account = account()
        await model.sync(account: account)
        let old = try XCTUnwrap(model.web)
        model.clear()
        await model.sync(account: account)
        let current = try XCTUnwrap(model.web)
        await model.callback("old", webAttempt: old)
        XCTAssertEqual(service.callbackCount, 0)
        await model.callback("current", webAttempt: current)
        XCTAssertEqual(service.callbackCount, 1)
        XCTAssertEqual(model.visibleItems, [])
        await model.callback("again", webAttempt: current)
        XCTAssertEqual(service.callbackCount, 1)
    }
    func testActivityUnavailableChallengeClosesAttempt() async {
        let service = ActivityFake(), model = ShiguangModel(service: service)
        service.auth = .failure(.authRequired)
        service.canContinue = false
        await model.sync(account: account())
        XCTAssertNil(model.web)
        XCTAssertEqual(model.issue, .authRequired)
        XCTAssertEqual(service.cancelCount, 1)
    }
    func testActivityFailureAndLateResult() async {
        let service = ActivityFake(), model = ShiguangModel(service: service)
        service.auth = .failure(.network)
        await model.sync(account: account())
        XCTAssertEqual(model.issue, .network)
        XCTAssertNil(model.visibleItems)
        XCTAssertNil(model.web)
        XCTAssertEqual(service.cancelCount, 1)
        service.delay = true
        let work = Task { await model.sync(account: account()) }
        while service.pending == nil { await Task.yield() }
        model.clear()
        service.pending?.resume(returning: .success(ActivityPage(rows: [], next: nil)))
        await work.value
        XCTAssertNil(model.visibleItems)
    }
    func testWebCallbackRequiresMainFrameGet() {
        let url = URL(string: "https://dekt.upc.edu.cn/caslogin.jsp?ticket=synthetic")!
        XCTAssertTrue(ShiguangWebPolicy.callback(url, method: "GET", mainFrame: true))
        XCTAssertFalse(ShiguangWebPolicy.callback(url, method: "POST", mainFrame: true))
        XCTAssertFalse(ShiguangWebPolicy.callback(url, method: "GET", mainFrame: false))
        XCTAssertFalse(ShiguangWebPolicy.callback(URL(string: "https://evil.invalid/caslogin.jsp?ticket=synthetic")!, method: "GET", mainFrame: true))
    }
    func testAccountRevisionImmediatelyHidesBothModules() async {
        let vault = NativeReadVault()
        let changing = SchoolAccountModel(vault: vault)
        changing.restore()
        let exam = JwxtExamsModel(service: ExamFake()), activity = ShiguangModel(service: ActivityFake())
        await exam.sync(account: changing)
        await activity.sync(account: changing)
        XCTAssertNotNil(exam.visibleOptions)
        XCTAssertNotNil(activity.visibleItems)
        vault.version = "v2"
        changing.restore()
        XCTAssertNil(exam.visibleOptions)
        XCTAssertNil(activity.visibleItems)
        exam.clear(); activity.clear()
    }
    private func account() -> SchoolAccountModel {
        let account = SchoolAccountModel(vault: NativeReadVault()); account.restore(); return account
    }
}
@MainActor private final class NativeReadVault: SchoolAccountVault {
    var version = "v1"
    func read() throws -> SchoolAccountRecord? { SchoolAccountRecord(credential: SchoolAccountCredential(username: "fixture", password: "fixture"), version: version) }
    func write(_ record: SchoolAccountRecord) throws { }
    func delete() throws { }
}
@MainActor private final class ExamFake: ExamService {
    let options = ExamOptions(terms: [ExamChoice(id: "1", title: "学期")], categories: [ExamChoice(id: "1", title: "类别")])
    var queryResult: Result<[ExamRow], PocketIssue> = .success([])
    var delay = false, cancelCount = 0
    var pending: CheckedContinuation<Result<ExamOptions, PocketIssue>, Never>?
    func begin() async -> Result<ExamAttempt, PocketIssue> {
        .success(ExamAttempt(authenticate: { _, _ in
            if self.delay { return await withCheckedContinuation { self.pending = $0 } }
            return .success(self.options)
        }, query: { _, _ in self.queryResult }, cancel: { self.cancelCount += 1 }, end: {}))
    }
}
@MainActor private final class ActivityFake: ActivityService {
    var auth: Result<ActivityPage, PocketIssue> = .success(ActivityPage(rows: [], next: nil))
    var pageResult: Result<ActivityPage, PocketIssue> = .success(ActivityPage(rows: [], next: nil))
    var detailResult: Result<ActivityDetail, PocketIssue> = .failure(.invalidResponse)
    var lastPageKeyword: String?
    var canContinue = true
    var delay = false, callbackCount = 0, cancelCount = 0
    var pending: CheckedContinuation<Result<ActivityPage, PocketIssue>, Never>?
    func begin() async -> Result<ActivityAttempt, PocketIssue> {
        .success(ActivityAttempt(authenticate: { _, _ in
            if self.delay { return await withCheckedContinuation { self.pending = $0 } }
            return self.auth
        }, callback: { _, _ in self.callbackCount += 1; return .success(ActivityPage(rows: [], next: nil)) },
           page: { _, keyword in self.lastPageKeyword = keyword; return self.pageResult }, detail: { _ in self.detailResult }, canContinueOfficial: { self.canContinue }, cancel: { self.cancelCount += 1 }, end: {}))
    }
}
