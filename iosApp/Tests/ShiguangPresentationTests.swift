import XCTest
@testable import UPCPocket

final class ShiguangPresentationTests: XCTestCase {
    private struct SampleItem: Sendable {
        let id: String
        let kind: ShiguangItemKind
        let fields: [String: String]
    }

    private let referenceNow: Date = {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "Asia/Shanghai")
        components.year = 2026
        components.month = 11
        components.day = 13
        components.hour = 12
        components.minute = 0
        components.second = 0
        return components.date!
    }()

    func testFilterSupportsSecondsDateOnlyRangesSeparatorsAndExplicitStatus() {
        let items: [SampleItem] = [
            SampleItem(id: "secondsEnded", kind: .activity, fields: ["活动时间": "2026-11-12 14:00:00 至 2026-11-12 16:00:30"]),
            SampleItem(id: "secondsFuture", kind: .activity, fields: ["活动时间": "2026-11-13 08:00:00 - 10:00:00"]),
            SampleItem(id: "dateRangeEnded", kind: .activity, fields: ["活动时间": "2026-11-10 至 2026-11-12"]),
            SampleItem(id: "dateRangeToday", kind: .activity, fields: ["活动时间": "2026-11-10 至 2026-11-13"]),
            SampleItem(id: "dateRangeReversed", kind: .activity, fields: ["活动时间": "2026-11-12 至 2026-11-10"]),
            SampleItem(id: "doubleDashEnded", kind: .activity, fields: ["活动时间": "2026-11-12 14:00 -- 16:00"]),
            SampleItem(id: "isoTEnded", kind: .activity, fields: ["活动时间": "2026-11-12T14:00——16:00"]),
            SampleItem(id: "chineseColonEnded", kind: .activity, fields: ["活动时间": "2026-11-12 14：00 至 16：00"]),
            SampleItem(id: "shortEndDateEnded", kind: .activity, fields: ["活动时间": "2026-11-10 14:00 至 11-12 16:00"]),
            SampleItem(id: "trailingNoteEnded", kind: .activity, fields: ["活动时间": "2026-11-12 14:00 至 16:00 (线下)"]),
            SampleItem(id: "statusEnded", kind: .activity, fields: ["活动状态": "已结束"]),
            SampleItem(id: "statusActivityEnded", kind: .activity, fields: ["状态": "活动已结束"]),
            SampleItem(id: "signupEndedOnly", kind: .activity, fields: ["活动状态": "报名已结束"]),
            SampleItem(id: "altKeyEnded", kind: .activity, fields: ["起止时间": "2026-11-11 09:00 至 11:00"]),
            SampleItem(id: "altEndKeyEnded", kind: .activity, fields: ["活动结束时间": "2026-11-12 18:00:00"]),
        ]
        // At 12:00 Shanghai time, 08:00-10:00 has already ended; mirror Android's `now` before 10:00 or adjust test input.
        var morningComponents = DateComponents()
        morningComponents.calendar = Calendar(identifier: .gregorian)
        morningComponents.timeZone = TimeZone(identifier: "Asia/Shanghai")
        morningComponents.year = 2026
        morningComponents.month = 11
        morningComponents.day = 13
        morningComponents.hour = 9
        morningComponents.minute = 0
        morningComponents.second = 0
        let morningNow = morningComponents.date!

        let result = ShiguangActivityTiming.filter(
            items: items,
            kind: \.kind,
            fields: \.fields,
            filter: .all,
            hideEnded: true,
            now: morningNow
        )

        XCTAssertEqual(
            result.visible.map(\.id),
            ["secondsFuture", "dateRangeToday", "dateRangeReversed", "signupEndedOnly"]
        )
        XCTAssertEqual(result.kindMatchedCount, 15)
        XCTAssertEqual(result.hiddenEndedCount, 11)

        let practiceItems = items + [
            SampleItem(id: "practice", kind: .socialPractice, fields: ["活动时间": "2026-11-14 09:00 至 11:00"]),
        ]
        let practiceResult = ShiguangActivityTiming.filter(
            items: practiceItems,
            kind: \.kind,
            fields: \.fields,
            filter: .socialPractice,
            hideEnded: true,
            now: morningNow
        )
        XCTAssertEqual(practiceResult.visible.map(\.id), ["practice"])
        XCTAssertEqual(practiceResult.kindMatchedCount, 1)
        XCTAssertEqual(practiceResult.hiddenEndedCount, 0)

        let showingAll = ShiguangActivityTiming.filter(
            items: items,
            kind: \.kind,
            fields: \.fields,
            filter: .campus,
            hideEnded: false,
            now: morningNow
        )
        XCTAssertEqual(showingAll.visible.count, 15)
        XCTAssertEqual(showingAll.hiddenEndedCount, 0)
    }

    func testInvalidCalendarDatesStayVisible() {
        let invalid = [
            SampleItem(id: "feb30", kind: .activity, fields: ["活动时间": "2026-02-30 14:00 至 16:00"]),
            SampleItem(id: "badHour", kind: .activity, fields: ["结束时间": "2026-11-12 25:00"]),
            SampleItem(id: "unknown", kind: .activity, fields: ["活动时间": "另行通知"]),
        ]
        let result = ShiguangActivityTiming.filter(
            items: invalid,
            kind: \.kind,
            fields: \.fields,
            filter: .all,
            hideEnded: true,
            now: referenceNow
        )
        XCTAssertEqual(result.visible.map(\.id), ["feb30", "badHour", "unknown"])
        XCTAssertEqual(result.hiddenEndedCount, 0)
    }

    func testStripsBrokenCountdownTemplateAndExtractsQuotaAndReview() {
        let raw = """
        活动报名中
        距报名结束还有天时分秒
        已报名1人，仅余2名额
        活动进行中
        距活动开始还有天时分秒
        活动进行中
        距活动结束还有天时分秒
        活动已结束
        天时分秒
        总名额3人，已报名1人
        报名需审核
        """

        let result = ShiguangDetailFormatter.parseDescription(raw)

        XCTAssertEqual(
            result.quota,
            ShiguangQuotaInfo(total: 3, signedUp: 1, remaining: 2, reviewNote: "报名需审核")
        )
        XCTAssertNil(result.body)
    }

    func testPreservesRealDescriptionBodyWhenMixedWithTemplateAndQuotaLines() {
        let raw = """
        活动报名中
        距报名结束还有天时分秒
        总名额20人，已报名12人
        无需审核

        请提前十分钟到场签到。
        如需请假请提前联系组织方。
        """

        let result = ShiguangDetailFormatter.parseDescription(raw)

        XCTAssertEqual(
            result.quota,
            ShiguangQuotaInfo(total: 20, signedUp: 12, remaining: 8, reviewNote: "无需审核")
        )
        XCTAssertEqual(result.body, "请提前十分钟到场签到。\n如需请假请提前联系组织方。")
    }

    func testDoesNotStripNormalProseMentioningQuotaNumbers() {
        let raw = "本场讲座总名额50人，先到先得，欢迎同学积极参与。\n单行状态保留：\n活动报名中"

        let result = ShiguangDetailFormatter.parseDescription(raw)

        XCTAssertNil(result.quota)
        XCTAssertEqual(result.body, raw)
    }

    func testMergesListFieldsWhenDetailIsEmptyAndDeduplicatesAliases() {
        let selected = [
            ShiguangOrderedField(label: "活动时间", value: "2026-12-25 14:00 至 16:00"),
            ShiguangOrderedField(label: "地点", value: "合成楼101"),
            ShiguangOrderedField(label: "分类", value: "志愿服务"),
            ShiguangOrderedField(label: "学时", value: "2"),
        ]
        XCTAssertEqual(ShiguangDetailFormatter.mergeFields(selected: selected, detail: []), selected)

        let partialDetail = [
            ShiguangOrderedField(label: "活动地点", value: "合成礼堂"),
            ShiguangOrderedField(label: "活动分类", value: "创新创业"),
            ShiguangOrderedField(label: "学时", value: " "),
            ShiguangOrderedField(label: "归属组织", value: "合成社团"),
        ]
        XCTAssertEqual(
            ShiguangDetailFormatter.mergeFields(selected: selected, detail: partialDetail),
            [
                ShiguangOrderedField(label: "活动时间", value: "2026-12-25 14:00 至 16:00"),
                ShiguangOrderedField(label: "学时", value: "2"),
                ShiguangOrderedField(label: "活动地点", value: "合成礼堂"),
                ShiguangOrderedField(label: "活动分类", value: "创新创业"),
                ShiguangOrderedField(label: "归属组织", value: "合成社团"),
            ]
        )
    }

    func testDetailAliasOverridesExistingCanonicalField() {
        let selected = [ShiguangOrderedField(label: "活动地点", value: "旧场地")]
        let detail = [ShiguangOrderedField(label: "地点", value: "新场地")]
        XCTAssertEqual(
            ShiguangDetailFormatter.mergeFields(selected: selected, detail: detail),
            [ShiguangOrderedField(label: "活动地点", value: "新场地")]
        )
    }
}
