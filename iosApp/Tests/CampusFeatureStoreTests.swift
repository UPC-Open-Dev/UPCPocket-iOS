import Foundation
import UPCPocketKit
import XCTest
@testable import UPCPocket

@MainActor
final class CampusFeatureStoreTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "CampusFeatureStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CampusFeatureStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeStore(
        defaults: UserDefaults,
        dir: URL,
        gradesStorage: (any GradesSnapshotStorage)? = nil,
        curriculumTargetFactory: (@MainActor () -> CurriculumTargetStore)? = nil,
        classroomFactoryCount: UnsafeMutablePointer<Int>? = nil,
        gradesFactoryCount: UnsafeMutablePointer<Int>? = nil,
        curriculumFactoryCount: UnsafeMutablePointer<Int>? = nil
    ) -> CampusFeatureStore {
        let resolvedGradesStorage = gradesStorage ?? StubGradesSnapshotStorage()
        let diagnostics = DiagnosticSettingsModel(defaults: defaults, rootDirectory: dir, exportDirectory: dir)
        let preferences = CampusPreferenceStore(defaults: defaults)
        let targetURL = dir.appendingPathComponent("curriculum-target.json")
        return CampusFeatureStore(
            preferences: preferences,
            diagnostics: diagnostics,
            classroomServiceFactory: {
                classroomFactoryCount?.pointee += 1
                return StubClassroomService()
            },
            gradesSnapshotStoreFactory: {
                gradesFactoryCount?.pointee += 1
                return resolvedGradesStorage
            },
            curriculumTargetStoreFactory: curriculumTargetFactory ?? {
                curriculumFactoryCount?.pointee += 1
                return CurriculumTargetStore(fileURL: targetURL)
            }
        )
    }

    func testDetailModelsStayUnloadedOnInitAndReuseInstancesOnDemand() throws {
        let defaults = makeDefaults()
        let dir = try makeTempDir()
        var classroomCreations = 0
        var gradesCreations = 0
        var curriculumCreations = 0

        let store = makeStore(
            defaults: defaults,
            dir: dir,
            classroomFactoryCount: &classroomCreations,
            gradesFactoryCount: &gradesCreations,
            curriculumFactoryCount: &curriculumCreations
        )

        XCTAssertFalse(store.hasLoadedClassrooms)
        XCTAssertFalse(store.hasLoadedLibrary)
        XCTAssertFalse(store.hasLoadedChaoxing)
        XCTAssertFalse(store.hasLoadedGrades)
        XCTAssertFalse(store.hasLoadedCurriculumTarget)
        XCTAssertEqual(classroomCreations, 0)
        XCTAssertEqual(gradesCreations, 0)
        XCTAssertEqual(curriculumCreations, 0)

        let firstClassrooms = store.classrooms()
        let secondClassrooms = store.classrooms()
        XCTAssertTrue(store.hasLoadedClassrooms)
        XCTAssertTrue(firstClassrooms === secondClassrooms)
        XCTAssertEqual(classroomCreations, 1)

        let firstLibrary = store.library()
        XCTAssertTrue(store.hasLoadedLibrary)
        XCTAssertTrue(firstLibrary === store.library())

        let firstChaoxing = store.chaoxing()
        XCTAssertTrue(store.hasLoadedChaoxing)
        XCTAssertTrue(firstChaoxing === store.chaoxing())

        let firstGrades = store.grades()
        XCTAssertTrue(store.hasLoadedGrades)
        XCTAssertTrue(firstGrades === store.grades())
        XCTAssertEqual(gradesCreations, 1)

        let firstTarget = store.curriculumTarget()
        XCTAssertTrue(store.hasLoadedCurriculumTarget)
        XCTAssertTrue(firstTarget === store.curriculumTarget())
        XCTAssertEqual(curriculumCreations, 1)
    }

    func testPreferredCampusPropagatesBeforeAndAfterClassroomModelLoad() throws {
        let defaults = makeDefaults()
        let dir = try makeTempDir()
        let store = makeStore(defaults: defaults, dir: dir)

        XCTAssertEqual(store.preferences.preferredCampus, .tangdaowan)
        store.setPreferredCampus(.guzhenkou)
        XCTAssertEqual(store.preferences.preferredCampus, .guzhenkou)
        XCTAssertEqual(defaults.string(forKey: "preferredCampus"), CampusChoice.guzhenkou.rawValue)
        XCTAssertFalse(store.hasLoadedClassrooms)

        let classrooms = store.classrooms()
        XCTAssertEqual(classrooms.preferredCampus, .guzhenkou)

        store.setPreferredCampus(.tangdaowan)
        XCTAssertEqual(store.preferences.preferredCampus, .tangdaowan)
        XCTAssertEqual(classrooms.preferredCampus, .tangdaowan)
    }

    func testAccountCleanupWorksWithoutLoadingModelsAndPropagatesErrors() async throws {
        let defaults = makeDefaults()
        let dir = try makeTempDir()
        let gradesStorage = StubGradesSnapshotStorage()
        let targetURL = dir.appendingPathComponent("curriculum-target.json")
        try Data("{\"cohort\":2025}".utf8).write(to: targetURL)

        let store = makeStore(defaults: defaults, dir: dir, gradesStorage: gradesStorage)
        let account = SchoolAccountModel(vault: StubSchoolAccountVault())

        // No-ops when unloaded
        store.restoreLoadedAccountDetails(account: account)
        store.handleAccountRevisionChange(1)
        store.signOutChaoxing()
        XCTAssertFalse(store.hasLoadedGrades)
        XCTAssertFalse(store.hasLoadedCurriculumTarget)
        XCTAssertFalse(store.hasLoadedChaoxing)

        try await store.clearGradesForAccountChange()
        XCTAssertEqual(gradesStorage.clearCount, 1)
        XCTAssertFalse(store.hasLoadedGrades)

        try store.clearCurriculumTargetForAccountChange()
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
        XCTAssertFalse(store.hasLoadedCurriculumTarget)

        // Loaded cleanup clears both in-memory models and disk storage
        _ = store.grades()
        let loadedTarget = store.curriculumTarget()
        XCTAssertTrue(store.hasLoadedGrades)
        XCTAssertTrue(store.hasLoadedCurriculumTarget)

        try Data("{\"cohort\":2025}".utf8).write(to: targetURL)
        loadedTarget.restore(account: account)
        try await store.clearGradesForAccountChange()
        XCTAssertEqual(gradesStorage.clearCount, 2)
        try store.clearCurriculumTargetForAccountChange()
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))

        gradesStorage.shouldThrowOnClear = true
        do {
            try await store.clearGradesForAccountChange()
            XCTFail("Expected SchoolAccountError.cleanup")
        } catch SchoolAccountError.cleanup {
            XCTAssertTrue(store.hasLoadedGrades)
        }
    }
}

private enum StubError: Error {
    case boom
}

@MainActor
private final class StubClassroomService: ClassroomService {
    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        .success(ClassroomAvailability(buildings: ["全部"], rooms: []))
    }

    func schedule(roomID: String, day: String) async -> Result<ClassroomDaySchedule, PocketIssue> {
        .failure(.network)
    }
}

private final class StubGradesSnapshotStorage: GradesSnapshotStorage {
    var restoresInBackground: Bool { true }
    var clearCount = 0
    var shouldThrowOnClear = false

    func load() -> GradesSnapshotLoadResult { .missing }
    func save(_ snapshot: GradesSnapshot) throws {}
    func clear() throws {
        clearCount += 1
        if shouldThrowOnClear { throw StubError.boom }
    }
    func loadAsync() async -> GradesSnapshotLoadResult { .missing }
    func saveAsync(_ snapshot: GradesSnapshot) async throws {}
    func clearAsync() async throws {
        clearCount += 1
        if shouldThrowOnClear { throw StubError.boom }
    }
}

@MainActor
private final class StubSchoolAccountVault: SchoolAccountVault {
    var record: SchoolAccountRecord?
    func read() throws -> SchoolAccountRecord? { record }
    func write(_ record: SchoolAccountRecord) throws { self.record = record }
    func delete() throws { record = nil }
}
