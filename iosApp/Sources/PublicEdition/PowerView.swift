import SwiftUI

struct PowerView: View {
    let model: PowerModel
    let initialCampus: CampusChoice
    @State private var campus: CampusChoice

    init(model: PowerModel, initialCampus: CampusChoice = .tangdaowan) {
        self.model = model
        self.initialCampus = initialCampus
        _campus = State(initialValue: initialCampus)
    }

    var body: some View {
        PageScroll(maxWidth: 700) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("校区", selection: $campus) {
                    ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented)
                ClosedSourceNotice()
                if campus == .tangdaowan { TangdaowanPowerView(model: model) }
            }
        }
        .navigationTitle("宿舍电量")
        .onChange(of: initialCampus) { _, next in campus = next }
    }
}
