import SwiftUI

@MainActor enum EditionViews {
    static let online = false
    static var extraServices: [CampusService] { [] }
    static func grades(model: GradesModel, target: CurriculumTargetStore, openCurriculum: @escaping () -> Void, open: @escaping (URL) -> Void) -> some View {
        GradesView(model: model, curriculumTarget: target, openCurriculum: openCurriculum)
    }
    static func library(model: LibraryModel, chaoxing: ChaoxingModel, open: @escaping (URL) -> Void) -> some View { LibraryBranchesView() }
    static func power(model: PowerModel, campus: CampusChoice, open: @escaping (URL) -> Void) -> some View { PowerView(model: model, initialCampus: campus) }
    static func station(openAccount: @escaping () -> Void, open: @escaping (URL) -> Void) -> some View { ClosedSourcePage(title: "e站通") }
    static func exams(open: @escaping (URL) -> Void) -> some View { ClosedSourcePage(title: "教务系统") }
    static func shiguang(open: @escaping (URL) -> Void) -> some View { ShiguangView() }
    static func card(model: CardBalanceModel, openAccount: @escaping () -> Void, open: @escaping (URL) -> Void) -> some View { CardBalanceView(model: model, openAccount: openAccount) }
}
