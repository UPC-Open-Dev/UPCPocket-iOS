import SwiftUI
import UPCPocketKit

struct CampusMapCanvas: View {
    let data: MapCampus
    let route: MapRoute?
    let progressPosition: CampusRoutePosition?
    let start: MapPlace?
    let end: MapPlace?
    let userLocation: MapPoint?
    let headingDegrees: Double?
    let scale: CGFloat
    let offset: CGSize

    var body: some View {
        ClosedSourceNotice(detail: "校园地图数据与导航实现已按安全要求闭源。")
    }
}
