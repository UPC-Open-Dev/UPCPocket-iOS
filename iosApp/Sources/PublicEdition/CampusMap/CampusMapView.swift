import SwiftUI

@MainActor
struct CampusMapView: View {
    @State private var model: CampusNavigationModel

    init(preferredCampus: CampusChoice, initialRequest: CampusMapRequest? = nil) {
        let model = CampusNavigationModel(preferredCampus: preferredCampus)
        model.load(initialRequest: initialRequest)
        _model = State(initialValue: model)
    }

    var body: some View {
        PageScroll(maxWidth: 640) {
            VStack(alignment: .leading, spacing: 12) {
                ClosedSourceNotice(detail: model.notice ?? PocketIssue.closedSource.detail)
                if let request = model.unresolvedRequest {
                    LabeledContent("请求地点", value: request.displayLabel)
                }
            }
        }
        .navigationTitle("校园地图")
    }
}
