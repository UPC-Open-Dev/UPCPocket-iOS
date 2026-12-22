import SwiftUI
import UPCPocketKit

struct JwxtAcademicContent: View {
    let model: JwxtExamsModel
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.area.sections.count > 1 {
                SectionButtons(items: model.area.sections, selected: model.academicSection, title: "查询项目") { section in
                    Task { await model.openAcademic(section) }
                }.disabled(model.busy)
            }
            if model.isAuthorized {
                filters
                if let data = model.visibleAcademic, let page = data.page, !data.filtersChanged {
                    if page.groups.lazy.map({ $0.rows.count }).reduce(0, +) > 16 {
                        PocketCard {
                            TextField("搜索当前结果", text: $search)
                                .textInputAutocapitalization(.never)
                        }
                    }
                    JwxtAcademicResults(page: page, search: search, busy: model.busy) { row in
                        Task { await model.openGradeDetail(row) }
                    }
                    if page.pageNumber > 0 {
                        HStack {
                            Button("上一页") { Task { await model.queryAcademic(page: page.pageNumber - 1) } }
                                .disabled(page.pageNumber <= 1)
                            Spacer()
                            Text("第\(page.pageNumber)页").font(.subheadline)
                            Spacer()
                            Button("下一页") { Task { await model.queryAcademic(page: page.pageNumber + 1) } }
                                .disabled(!page.hasNextPage)
                        }
                        .disabled(model.busy)
                    }
                }
            }
        }
        .onChange(of: model.academicSection) { _, _ in search = "" }
        .onChange(of: model.isAuthorized) { _, authorized in if !authorized { search = "" } }
    }

    private var filters: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                if let data = model.visibleAcademic, let options = data.page?.options {
                    if let value = data.term, !options.terms.isEmpty {
                        Picker("学期", selection: Binding(get: { model.visibleAcademic?.term ?? value },
                                                        set: { model.selectAcademic(term: $0) })) {
                            ForEach(options.terms, id: \.value) { Text($0.label).tag($0.value) }
                        }
                        .accessibilityLabel("学期")
                    }
                    if let value = data.secondary, !options.secondary.isEmpty {
                        Picker(model.academicSection.secondaryTitle,
                               selection: Binding(get: { model.visibleAcademic?.secondary ?? value },
                                                  set: { model.selectAcademic(secondary: $0) })) {
                            ForEach(options.secondary, id: \.value) { Text($0.label).tag($0.value) }
                        }
                        .accessibilityLabel(model.academicSection.secondaryTitle)
                    }
                }
                Button(model.visibleAcademic?.page?.options == nil ? "读取\(model.academicSection.rawValue)" : "查询") {
                    Task { await model.queryAcademic() }
                }
                .pocketPrimaryButton()
            }
        }
        .disabled(model.busy)
    }
}

struct SectionButtons<Item: RawRepresentable & Identifiable & Equatable>: View where Item.RawValue == String {
    let items: [Item]
    let selected: Item
    let title: String
    let select: (Item) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    Button {
                        select(item)
                    } label: {
                        Text(item.rawValue)
                            .font(.subheadline.weight(selected == item ? .semibold : .regular))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 44)
                            .background(selected == item ? Color.accentColor.opacity(0.16) : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == item ? [.isSelected] : [])
                }
            }
        }
        .pocketHorizontalScrollFade()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

struct JwxtAcademicResults: View {
    let page: JwxtAcademicPage
    var search = ""
    var busy = false
    var openDetail: ((JwxtAcademicRow) -> Void)?

    var body: some View {
        let keyword = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = page.groups.enumerated().map { (index, group) in
            (index, group, group.rows.filter { row in
                keyword.isEmpty || row.title.localizedCaseInsensitiveContains(keyword) ||
                    row.fields.contains { $0.value.localizedCaseInsensitiveContains(keyword) }
            })
        }.filter { !$0.2.isEmpty }
        LazyVStack(alignment: .leading, spacing: 12) {
            if !page.summary.isEmpty {
                PocketCard { fields(page.summary) }
            }
            if groups.isEmpty && (page.summary.isEmpty || !keyword.isEmpty) {
                StatePanel(title: keyword.isEmpty ? "暂无记录" : "没有匹配的记录",
                           detail: keyword.isEmpty ? "教务系统未返回相关记录。" : "换个关键词再试。",
                           icon: "list.bullet")
            }
            ForEach(groups, id: \.0) { _, group, rows in
                if !group.title.isEmpty {
                    Text(group.title).font(.headline).accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    PocketCard(usesGlass: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !row.title.isEmpty { Text(row.title).font(.headline) }
                            fields(row.fields)
                            if row.hasDetail, let openDetail {
                                Button("查看平时成绩明细") { openDetail(row) }
                                    .disabled(busy)
                            }
                        }
                    }
                }
            }
        }
    }

    private func fields(_ entries: [JwxtAcademicField]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, field in
                LabeledContent(field.title, value: field.value)
            }
        }
    }
}
