import Foundation
import Observation
import UPCPocketKit

/// Persists root-level campus preference without eagerly instantiating detail feature models.
@MainActor @Observable
final class CampusPreferenceStore {
    private static let campusKey = "preferredCampus"

    @ObservationIgnored let defaults: UserDefaults
    private(set) var preferredCampus: CampusChoice

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferredCampus = defaults.string(forKey: Self.campusKey)
            .flatMap(CampusChoice.init(rawValue:)) ?? .tangdaowan
    }

    func setPreferredCampus(_ campus: CampusChoice) {
        guard preferredCampus != campus else { return }
        preferredCampus = campus
        defaults.set(campus.rawValue, forKey: Self.campusKey)
    }
}

/// Lazily instantiates detail-screen models on first navigation while preserving account-change cleanup.
@MainActor
final class CampusFeatureStore {
    let preferences: CampusPreferenceStore
    private let diagnostics: DiagnosticSettingsModel
    private let classroomServiceFactory: @MainActor () -> any ClassroomService
    private let gradesSnapshotStoreFactory: @MainActor () -> any GradesSnapshotStorage
    private let curriculumTargetStoreFactory: @MainActor () -> CurriculumTargetStore

    private var _classrooms: ClassroomModel?
    private var _library: LibraryModel?
    private var _chaoxing: ChaoxingModel?
    private var _grades: GradesModel?
    private var _curriculumTarget: CurriculumTargetStore?
    private var _lostFound: LostFoundModel?
    private var _communityAuth: CommunityAuthModel?
    private var _dining: DiningModel?
    private var _courseEval: CourseEvalModel?

    var hasLoadedClassrooms: Bool { _classrooms != nil }
    var hasLoadedLibrary: Bool { _library != nil }
    var hasLoadedChaoxing: Bool { _chaoxing != nil }
    var hasLoadedGrades: Bool { _grades != nil }
    var hasLoadedCurriculumTarget: Bool { _curriculumTarget != nil }
    var hasLoadedLostFound: Bool { _lostFound != nil }
    var hasLoadedCommunityAuth: Bool { _communityAuth != nil }
    var hasLoadedDining: Bool { _dining != nil }
    var hasLoadedCourseEval: Bool { _courseEval != nil }

    init(
        preferences: CampusPreferenceStore? = nil,
        diagnostics: DiagnosticSettingsModel,
        classroomServiceFactory: @escaping @MainActor () -> any ClassroomService = { SchoolKitService() },
        gradesSnapshotStoreFactory: @escaping @MainActor () -> any GradesSnapshotStorage = { GradesSnapshotStore() },
        curriculumTargetStoreFactory: @escaping @MainActor () -> CurriculumTargetStore = { CurriculumTargetStore() }
    ) {
        self.preferences = preferences ?? CampusPreferenceStore()
        self.diagnostics = diagnostics
        self.classroomServiceFactory = classroomServiceFactory
        self.gradesSnapshotStoreFactory = gradesSnapshotStoreFactory
        self.curriculumTargetStoreFactory = curriculumTargetStoreFactory
    }

    func setPreferredCampus(_ campus: CampusChoice) {
        preferences.setPreferredCampus(campus)
        _classrooms?.setPreferredCampus(campus)
    }

    func classrooms() -> ClassroomModel {
        if let _classrooms { return _classrooms }
        let model = ClassroomModel(service: classroomServiceFactory(), defaults: preferences.defaults)
        if model.preferredCampus != preferences.preferredCampus {
            model.setPreferredCampus(preferences.preferredCampus)
        }
        _classrooms = model
        return model
    }

    func library() -> LibraryModel {
        if let _library { return _library }
        let model = LibraryModel()
        _library = model
        return model
    }

    func chaoxing() -> ChaoxingModel {
        if let _chaoxing { return _chaoxing }
        let model = ChaoxingModel()
        _chaoxing = model
        return model
    }

    func grades() -> GradesModel {
        if let _grades { return _grades }
        let model = GradesModel(snapshotStore: gradesSnapshotStoreFactory(), diagnostics: diagnostics)
        _grades = model
        return model
    }

    func curriculumTarget() -> CurriculumTargetStore {
        if let _curriculumTarget { return _curriculumTarget }
        let store = curriculumTargetStoreFactory()
        _curriculumTarget = store
        return store
    }

    func lostFound() -> LostFoundModel {
        if let _lostFound { return _lostFound }
        let model = LostFoundModel(
            initialCampus: { [weak preferences] in
                preferences.map { LostFoundCampus(campusChoice: $0.preferredCampus) }
            }
        )
        _lostFound = model
        return model
    }

    /// Isolated community campus-email session shared by Dining and Course Eval.
    /// Deliberately NOT registered in AccountCleanupCoordinator.
    func communityAuth() -> CommunityAuthModel {
        if let _communityAuth { return _communityAuth }
        let model = CommunityAuthModel()
        _communityAuth = model
        return model
    }

    func dining() -> DiningModel {
        if let _dining { return _dining }
        let model = DiningModel(communityAuth: communityAuth())
        _dining = model
        return model
    }

    func courseEval() -> CourseEvalModel {
        if let _courseEval { return _courseEval }
        let model = CourseEvalModel(communityAuth: communityAuth())
        _courseEval = model
        return model
    }

    func restoreLoadedAccountDetails(account: SchoolAccountModel) {
        _grades?.restore(account: account)
        _curriculumTarget?.restore(account: account)
    }

    func handleAccountRevisionChange(_ revision: Int) {
        _chaoxing?.handleAccountRevisionChange(revision)
    }

    func signOutChaoxing() {
        _chaoxing?.signOut()
    }

    func clearGradesForAccountChange() async throws {
        if let _grades {
            try await _grades.clearForAccountChange()
            return
        }
        do {
            try await gradesSnapshotStoreFactory().clearAsync()
        } catch {
            throw SchoolAccountError.cleanup
        }
    }

    func clearCurriculumTargetForAccountChange() throws {
        if let _curriculumTarget {
            try _curriculumTarget.clearForAccountChange()
            return
        }
        try curriculumTargetStoreFactory().clearForAccountChange()
    }
}
