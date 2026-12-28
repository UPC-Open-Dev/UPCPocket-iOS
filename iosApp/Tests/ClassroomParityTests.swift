import XCTest
@testable import UPCPocket

@MainActor
final class ClassroomParityTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "ClassroomParityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testPeriodGroupDefinitionsAndToggleBehavior() {
        XCTAssertEqual(ClassroomPeriodGroup.morning.periods, [1, 2, 3, 4, 5])
        XCTAssertEqual(ClassroomPeriodGroup.morning.rangeLabel, "1–5")
        XCTAssertEqual(ClassroomPeriodGroup.afternoon.periods, [6, 7, 8, 9])
        XCTAssertEqual(ClassroomPeriodGroup.afternoon.rangeLabel, "6–9")
        XCTAssertEqual(ClassroomPeriodGroup.evening.periods, [10, 11, 12, 13])
        XCTAssertEqual(ClassroomPeriodGroup.evening.rangeLabel, "10–13")

        XCTAssertEqual(
            ClassroomPresentation.groupSelectionState(selected: [], group: .morning),
            .none
        )
        XCTAssertEqual(
            ClassroomPresentation.groupSelectionState(selected: [1, 3], group: .morning),
            .partial
        )
        XCTAssertEqual(
            ClassroomPresentation.groupSelectionState(selected: [1, 2, 3, 4, 5], group: .morning),
            .all
        )

        // Partial selection expands to full group before a second tap clears the group.
        let completed = ClassroomPresentation.toggleGroup(selected: [1, 3, 6], group: .morning)
        XCTAssertEqual(completed, [1, 2, 3, 4, 5, 6])
        let cleared = ClassroomPresentation.toggleGroup(selected: completed, group: .morning)
        XCTAssertEqual(cleared, [6])

        XCTAssertEqual(ClassroomPresentation.formatPeriods([1, 2, 3, 5, 10]), "1–3、5、10")
        XCTAssertEqual(ClassroomPresentation.formatPeriods([]), "")
    }

    func testZhuoyueWingFilterAndBuildingGroupOrdering() {
        let rooms = [
            AvailableClassroom(id: "z-a101", name: "卓越A101", building: "卓越教学楼", capacity: 120, available: true, campus: "古镇口校区"),
            AvailableClassroom(id: "z-b203", name: "卓越 B 203", building: "卓越教学楼", capacity: 80, available: false, campus: "古镇口校区"),
            AvailableClassroom(id: "z-other", name: "工程实训室", building: "卓越教学楼", capacity: 40, available: true, campus: "古镇口校区"),
            AvailableClassroom(id: "t-101", name: "卓越A101", building: "新能源大楼", capacity: 60, available: true, campus: "古镇口校区"),
        ]
        let raw = ClassroomAvailability(
            buildings: ["全部", "卓越教学楼", "新能源大楼"],
            rooms: rooms,
            fetchedAt: .now,
            query: ClassroomFilters(campus: .guzhenkou, day: "2026-12-06")
        )

        let wingA = ClassroomPresentation.filterZhuoyueWing(raw, campus: .guzhenkou, filter: .a)
        XCTAssertEqual(wingA.rooms.map(\.id), ["z-a101"])

        let wingB = ClassroomPresentation.filterZhuoyueWing(raw, campus: .guzhenkou, filter: .b)
        XCTAssertEqual(wingB.rooms.map(\.id), ["z-b203"])

        // Wing filter does not alter Tangdaowan results.
        let tangdaowanFiltered = ClassroomPresentation.filterZhuoyueWing(raw, campus: .tangdaowan, filter: .a)
        XCTAssertEqual(tangdaowanFiltered.rooms.count, 4)

        let allGroups = ClassroomPresentation.displayGroups(for: rooms, onlyAvailable: false)
        XCTAssertEqual(allGroups.map(\.building), ["卓越教学楼", "新能源大楼"])
        XCTAssertEqual(allGroups[0].freeCount, 2)
        XCTAssertEqual(allGroups[0].totalCount, 3)

        let freeOnlyGroups = ClassroomPresentation.displayGroups(for: [rooms[1], rooms[2], rooms[3]], onlyAvailable: true)
        XCTAssertEqual(freeOnlyGroups.map(\.building), ["卓越教学楼", "新能源大楼"])
        XCTAssertEqual(freeOnlyGroups[0].rooms.map(\.id), ["z-other"])
        XCTAssertEqual(freeOnlyGroups[0].freeCount, 1)
        XCTAssertEqual(freeOnlyGroups[0].totalCount, 2)
    }

    func testClassroomModelPresetAutoQueryCustomModeAndRefreshFailureRetention() async {
        let service = ParityFakeClassroomService()
        let model = ClassroomModel(
            service: service,
            defaults: makeDefaults(),
            now: Date(timeIntervalSince1970: 1_765_000_000)
        )

        let initialFilters = model.filters
        service.nextResult = .success(ClassroomAvailability(
            buildings: ["全部", "东环"],
            rooms: [
                AvailableClassroom(id: "dh-101", name: "东环 101", building: "东环", capacity: 200, available: true),
                AvailableClassroom(id: "dh-102", name: "东环 102", building: "东环", capacity: 120, available: false),
            ],
            query: initialFilters
        ))

        await model.autoQueryIfNeeded()
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(model.matchingResult?.rooms.count, 2)

        // Second autoQueryIfNeeded with matching result deduplicates network call.
        await model.autoQueryIfNeeded()
        XCTAssertEqual(service.requests.count, 1)

        // Refresh failure retains matchingResult and reports lastError.
        service.nextResult = .failure(.network)
        await model.query()
        XCTAssertEqual(service.requests.count, 2)
        XCTAssertEqual(model.lastError, .network)
        XCTAssertEqual(model.matchingResult?.rooms.count, 2)

        // Applying detailed filters switches to custom mode without auto-querying and hides stale result.
        model.applyDetailedFilters(building: "东环", periods: [1, 2], customPeriodsExplicitlySelected: true)
        XCTAssertEqual(model.mode, .custom)
        XCTAssertNil(model.matchingResult)
        await model.autoQueryIfNeeded()
        XCTAssertEqual(service.requests.count, 2)

        // Choosing a preset restores preset mode.
        model.choosePreset(.afternoon)
        XCTAssertEqual(model.mode, .preset)
        XCTAssertEqual(model.filters.periods, ClassroomPeriodGroup.afternoon.periods)
    }

    func testInlineDragUsesOriginalAnchorAndSupportsRetraction() {
        let base: Set<Int> = [2, 3, 7]
        XCTAssertEqual(ClassroomPresentation.dragPeriods(from: base, anchor: 1, end: 5), [1, 2, 3, 4, 5, 7])
        XCTAssertEqual(ClassroomPresentation.dragPeriods(from: base, anchor: 1, end: 2), [1, 2, 3, 7])
        XCTAssertEqual(ClassroomPresentation.dragPeriods(from: base, anchor: 3, end: 1), [7])
        XCTAssertEqual(ClassroomPresentation.dragPeriods(from: base, anchor: 3, end: 3), [2, 7])
        XCTAssertEqual(ClassroomPresentation.roomColumns(width: 304, accessibility: false), 4)
        XCTAssertEqual(ClassroomPresentation.roomColumns(width: 220, accessibility: false), 2)
        XCTAssertEqual(ClassroomPresentation.roomColumns(width: 304, accessibility: true), 1)
        XCTAssertEqual(ClassroomPresentation.roomRowHeights([44, 74, 50, 90, 45], columns: 4), [90, 60])
    }

    func testClearPeriodsRetainsDirectoryAndPerCampusFilters() async {
        let name = "ClassroomDirectoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = ParityFakeClassroomService()
        let model = ClassroomModel(service: service, defaults: defaults)
        model.selectCampus(.guzhenkou)
        service.nextResult = .success(ClassroomAvailability(buildings: ["全部", "卓越教学楼"], rooms: [
            AvailableClassroom(id: "a", name: "卓越A101", building: "卓越教学楼", capacity: 50, available: false),
            AvailableClassroom(id: "b", name: "卓越B101", building: "卓越教学楼", capacity: nil),
        ]))
        await model.query()
        model.selectBuilding("卓越教学楼")
        model.selectWing(.a)
        model.setInlinePeriods([])
        await model.refreshSelection()
        XCTAssertNil(model.matchingResult)
        XCTAssertEqual(service.requests.count, 1)
        XCTAssertEqual(model.directoryRooms.map(\.id), ["a"])
        model.selectCampus(.tangdaowan)
        model.selectCampus(.guzhenkou)
        XCTAssertEqual(model.filters.building, "卓越教学楼")
        XCTAssertEqual(model.wingFilter, .a)
        XCTAssertEqual(model.directoryRooms.map(\.id), ["a"])
    }

    func testCampusTabDragMathBoundsAndCenters() {
        let barWidth: CGFloat = 400
        let inset: CGFloat = 5
        let count = 4

        let width = CampusTabDragMath.slotWidth(barWidth: barWidth, horizontalInset: inset, count: count)
        XCTAssertEqual(width, 97.5, accuracy: 0.01)

        XCTAssertEqual(CampusTabDragMath.slotIndex(forX: -20, barWidth: barWidth, horizontalInset: inset, count: count), 0)
        XCTAssertEqual(CampusTabDragMath.slotIndex(forX: 50, barWidth: barWidth, horizontalInset: inset, count: count), 0)
        XCTAssertEqual(CampusTabDragMath.slotIndex(forX: 250, barWidth: barWidth, horizontalInset: inset, count: count), 2)
        XCTAssertEqual(CampusTabDragMath.slotIndex(forX: 500, barWidth: barWidth, horizontalInset: inset, count: count), 3)

        let leftOvershoot = CampusTabDragMath.continuousProgress(forX: -50, barWidth: barWidth, horizontalInset: inset, count: count)
        XCTAssertLessThan(leftOvershoot, 0)
        XCTAssertGreaterThan(leftOvershoot, -0.5)

        let rightOvershoot = CampusTabDragMath.continuousProgress(forX: 480, barWidth: barWidth, horizontalInset: inset, count: count)
        XCTAssertGreaterThan(rightOvershoot, 3)
        XCTAssertLessThan(rightOvershoot, 3.5)

        XCTAssertEqual(CampusTabDragMath.resolvedDropIndex(progress: -0.4, count: count), 0)
        XCTAssertEqual(CampusTabDragMath.resolvedDropIndex(progress: 1.49, count: count), 1)
        XCTAssertEqual(CampusTabDragMath.resolvedDropIndex(progress: 1.51, count: count), 2)
        XCTAssertEqual(CampusTabDragMath.resolvedDropIndex(progress: 3.8, count: count), 3)

        let c0 = CampusTabDragMath.pillCenterX(progress: 0, barWidth: barWidth, horizontalInset: inset, count: count)
        let c1 = CampusTabDragMath.pillCenterX(progress: 1, barWidth: barWidth, horizontalInset: inset, count: count)
        let c2 = CampusTabDragMath.pillCenterX(progress: 2, barWidth: barWidth, horizontalInset: inset, count: count)
        let c3 = CampusTabDragMath.pillCenterX(progress: 3, barWidth: barWidth, horizontalInset: inset, count: count)
        XCTAssertLessThan(c0, c1)
        XCTAssertLessThan(c1, c2)
        XCTAssertLessThan(c2, c3)
    }

    func testAppearanceSurfaceTitlesAndTransparency() {
        XCTAssertEqual(AppearanceSurface.glass.title, "液态玻璃")
        XCTAssertEqual(AppearanceSurface.solid.title, "质感")
        XCTAssertTrue(AppearanceSurface.glass.usesTransparency(reduceTransparency: false))
        XCTAssertFalse(AppearanceSurface.glass.usesTransparency(reduceTransparency: true))
        XCTAssertFalse(AppearanceSurface.solid.usesTransparency(reduceTransparency: false))
    }

    func testSplitRoomTitleExtractsCodeAndOptionalNote() {
        let cases: [(name: String, building: String, code: String, note: String?)] = [
            ("卓越A101", "卓越教学楼", "A101", nil),
            ("卓越A106 研究生专用", "卓越教学楼", "A106", "研究生专用"),
            ("卓越A106研究生专用", "卓越教学楼", "A106", "研究生专用"),
            ("卓越A122 自习室", "卓越教学楼", "A122", "自习室"),
            ("卓越A234 (空闲时段为有声自习室)", "卓越教学楼", "A234", "空闲时段为有声自习室"),
            ("卓越A234（空闲时段为有声自习室）", "卓越教学楼", "A234", "空闲时段为有声自习室"),
            ("卓越 B 203", "卓越教学楼", "B 203", nil),
            ("工程实训室", "卓越教学楼", "工程实训室", nil),
            ("东环 101", "东环", "东环 101", nil),
            ("东环101 阶梯教室", "东环", "东环101", "阶梯教室"),
            ("1号楼101", "1号楼", "1号楼101", nil),
            ("1号楼101 机房", "1号楼", "1号楼101", "机房"),
        ]
        for testCase in cases {
            let actual = ClassroomPresentation.splitRoomTitle(name: testCase.name, building: testCase.building)
            XCTAssertEqual(actual.code, testCase.code, "code mismatch for \(testCase.name)")
            XCTAssertEqual(actual.note, testCase.note, "note mismatch for \(testCase.name)")
        }
    }

    func testCompactDateAndTimetableGridMetrics() {
        XCTAssertEqual(CampusClock.compactDate("2026-01-10"), "1/10")
        XCTAssertEqual(CampusClock.compactDate("2026-12-28"), "12/28")

        let metrics = TimetableGridMetrics.resolve(availableWidth: 357, dayCount: 7)
        XCTAssertTrue(metrics.compact)
        XCTAssertEqual(metrics.rowHeight, 48, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(metrics.columnWidth, 44)
        let twoPeriodRatio = metrics.tileHeight(span: 2) / metrics.tileWidth
        XCTAssertLessThanOrEqual(twoPeriodRatio, 2.25)
    }
}

@MainActor
private final class ParityFakeClassroomService: ClassroomService {
    var requests: [ClassroomFilters] = []
    var nextResult: Result<ClassroomAvailability, PocketIssue> = .success(ClassroomAvailability(buildings: ["全部"], rooms: []))

    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        requests.append(filters)
        return nextResult
    }
}
