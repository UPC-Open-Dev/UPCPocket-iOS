import SwiftUI
import UPCPocketKit

struct JwxtClassroomContent: View {
    let model: JwxtExamsModel

    @State private var building = ""
    @State private var firstWeek: Int32 = 0
    @State private var lastWeek: Int32 = 0
    @State private var firstDay: Int32 = 0
    @State private var lastDay: Int32 = 0
    @State private var firstPeriod: Int32 = 0
    @State private var lastPeriod: Int32 = 0
    @State private var filterMore = false

    var body: some View {
        if model.isAuthorized {
            VStack(alignment: .leading, spacing: 14) {
                if let options = model.visibleClassroomOptions {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 10) {
                            picker("学期", options.terms, selection: Binding(get: { options.term }, set: { term in
                                Task { await model.loadClassroom(term: term) }
                            }))
                            picker("节次模式", options.periodModes, selection: Binding(get: { options.periodMode }, set: { mode in
                                Task { await model.loadClassroom(mode: mode) }
                            }))
                            picker("校区", options.campuses, selection: Binding(get: { options.campus }, set: { campus in
                                Task { await model.loadClassroom(campus: campus) }
                            }))
                            Picker("楼栋", selection: $building) {
                                Text("全部楼栋").tag("")
                                ForEach(options.buildings, id: \.value) { Text($0.label).tag($0.value) }
                            }
                            DisclosureGroup("周次、星期和节次", isExpanded: $filterMore) {
                                VStack(alignment: .leading, spacing: 8) {
                                    range("开始周次", upper: 30, selection: $firstWeek)
                                    range("结束周次", upper: 30, selection: $lastWeek)
                                    range("开始星期", upper: 7, selection: $firstDay)
                                    range("结束星期", upper: 7, selection: $lastDay)
                                    range("开始节次", upper: options.maxSections, selection: $firstPeriod)
                                    range("结束节次", upper: options.maxSections, selection: $lastPeriod)
                                }.padding(.top, 8)
                            }
                            Button("查询教室排课") {
                                let query = JwxtClassroomSelection(
                                    building: building, weekStart: firstWeek, weekEnd: lastWeek,
                                    weekdayStart: firstDay, weekdayEnd: lastDay, sectionStart: firstPeriod, sectionEnd: lastPeriod
                                )
                                Task { await model.queryClassroom(query) }
                            }
                            .pocketPrimaryButton()
                        }
                        .onChange(of: options.campus) { _, _ in building = "" }
                        .onChange(of: options.maxSections) { _, max in
                            if firstPeriod > max { firstPeriod = 0 }
                            if lastPeriod > max { lastPeriod = 0 }
                        }
                    }
                } else if !model.busy {
                    Button("重新读取教室查询选项") { Task { await model.loadClassroom() } }
                        .pocketSecondaryButton()
                }
                if let page = model.visibleClassroomGrid {
                    JwxtAcademicResults(page: page)
                }
            }
            .disabled(model.busy)
            .onChange(of: building) { _, _ in model.clearClassroomGrid() }
            .onChange(of: [firstWeek, lastWeek, firstDay, lastDay, firstPeriod, lastPeriod]) { _, _ in
                model.clearClassroomGrid()
            }
        }
    }

    private func picker(_ label: String, _ choices: [JwxtOption], selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
        }.accessibilityLabel(label)
    }

    private func range(_ label: String, upper: Int32, selection: Binding<Int32>) -> some View {
        Picker(label, selection: selection) {
            Text("不限").tag(Int32(0))
            ForEach(1...upper, id: \.self) { value in
                Text("\(value)").tag(value)
            }
        }.accessibilityLabel(label)
    }
}
