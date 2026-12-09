import Observation

@MainActor
@Observable
final class CampusNavigationModel {
    private(set) var campus: CampusChoice
    private(set) var unresolvedRequest: CampusMapRequest?
    private(set) var notice: String?

    init(preferredCampus: CampusChoice) {
        campus = preferredCampus
    }

    func load(initialRequest: CampusMapRequest?) {
        unresolvedRequest = initialRequest
        notice = "校园地图数据与导航实现已按安全要求闭源。"
    }
}
