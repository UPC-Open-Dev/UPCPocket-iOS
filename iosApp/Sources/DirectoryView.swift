import SwiftUI
import UIKit
import UPCPocketKit

struct OfficeDirectoryQuery: Equatable, Sendable {
    let campus: String
    let keyword: String
}

// Only a destination needs the immutable Kotlin detail. Row identity and text stay in Swift.
struct OfficeDirectoryResults: Sendable {
    struct Office: Identifiable, @unchecked Sendable {
        let id: String
        let name: String
        let title: String
        let detail: DirectoryOffice

        init(_ office: DirectoryOffice) {
            id = office.id
            name = office.name
            let unit = office.unit
            title = name == unit ? name : "\(unit) · \(name)"
            detail = office
        }
    }

    struct Unit: Identifiable, Sendable {
        let id: String
        let name: String
        let introduction: String
        let offices: [Office]
    }

    let query: OfficeDirectoryQuery
    let matches: [Office]
    let colleges: [Unit]
    let otherUnits: [Unit]

    var isEmpty: Bool { matches.isEmpty && colleges.isEmpty && otherUnits.isEmpty }
}

actor CampusDirectoryStore {
    static let shared = CampusDirectoryStore()
    private var directory: CampusDirectory?
    private var byCampus: [String: OfficeDirectoryResults] = [:]

    func results(for query: OfficeDirectoryQuery) -> OfficeDirectoryResults? {
        guard !Task.isCancelled, let directory = load() else { return nil }
        if !query.keyword.isEmpty {
            let matches = directory.search(campus: query.campus, keyword: query.keyword)
            return OfficeDirectoryResults(query: query, matches: matches.map(OfficeDirectoryResults.Office.init),
                                          colleges: [], otherUnits: [])
        }
        if let cached = byCampus[query.campus] { return cached }
        let offices = Dictionary(grouping: directory.search(campus: query.campus, keyword: ""), by: \.unitId)
        var colleges: [OfficeDirectoryResults.Unit] = []
        var others: [OfficeDirectoryResults.Unit] = []
        for unit in directory.unitsForCampus(campus: query.campus) {
            let id = unit.id
            let row = OfficeDirectoryResults.Unit(id: id, name: unit.name, introduction: unit.introduction,
                                                 offices: (offices[id] ?? []).map(OfficeDirectoryResults.Office.init))
            if unit.college { colleges.append(row) } else { others.append(row) }
        }
        let value = OfficeDirectoryResults(query: query, matches: [], colleges: colleges, otherUnits: others)
        byCampus[query.campus] = value
        return value
    }

    private func load() -> CampusDirectory? {
        if let directory { return directory }
        guard let raw = try? BundledJSONLoader.string(named: "DirectoryData") else { return nil }
        let parsed = CampusDirectory.companion.parse(raw: raw)
        directory = parsed
        return parsed
    }
}

struct DirectoryView: View {
    @Environment(\.toastCenter) private var toastCenter
    private enum Section: String, CaseIterable { case offices = "办公单位", faculty = "教师名录" }
    private enum CampusFilter: String, CaseIterable, Identifiable {
        case all = "全部", tangdaowan = "唐岛湾", guzhenkou = "古镇口", dongying = "东营科教园区"
        var id: Self { self }
        var code: String { switch self { case .all: "all"; case .tangdaowan: "tdw"; case .guzhenkou: "gzk"; case .dongying: "dy" } }
    }
    @State private var campus: CampusFilter
    @State private var keyword = ""
    @State private var section = Section.offices
    @State private var officeResults: OfficeDirectoryResults?
    @State private var loadFailed = false
    private let openMapTarget: ((CampusChoice, String, String) -> Void)?
    private let openCourseEval: ((String, Bool) -> Void)?

    init(
        preferredCampus: CampusChoice,
        openMapTarget: ((CampusChoice, String, String) -> Void)? = nil,
        openCourseEval: ((String, Bool) -> Void)? = nil
    ) {
        _campus = State(initialValue: preferredCampus == .tangdaowan ? .tangdaowan : .guzhenkou)
        self.openMapTarget = openMapTarget
        self.openCourseEval = openCourseEval
    }

    var body: some View {
        let query = section == .offices
            ? OfficeDirectoryQuery(campus: campus.code, keyword: keyword.trimmingCharacters(in: .whitespacesAndNewlines))
            : nil
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("通讯录类别", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if let query { officeDirectory(for: query) } else { FacultyDirectorySection(openCourseEval: openCourseEval) }
            }
        }
        .navigationTitle("校园通讯录")
        .task(id: query) {
            guard let query, officeResults?.query != query else { return }
            if !query.keyword.isEmpty { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            let results = await CampusDirectoryStore.shared.results(for: query)
            guard !Task.isCancelled else { return }
            officeResults = results
            loadFailed = results == nil
        }
    }

    @ViewBuilder private func officeDirectory(for query: OfficeDirectoryQuery) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索单位、地址或电话", text: $keyword)
                .lineLimit(1)
                .submitLabel(.search)
                .accessibilityLabel("搜索单位、事项、地址或电话")
            if !keyword.isEmpty {
                Button { keyword = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        ScrollView(.horizontal) {
            HStack(spacing: PocketStyle.Space.xs) {
                ForEach(CampusFilter.allCases) { item in
                    PocketChip(title: item.rawValue, selected: campus == item) {
                        campus = item
                    }
                }
            }
            .pocketGlassGroup()
        }
        .scrollIndicators(.hidden)
        .pocketHorizontalScrollFade()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("directory.campusFilter")

        if let results = officeResults {
            let isStale = results.query != query
            Group {
                if results.isEmpty {
                    let hasKeyword = !query.keyword.isEmpty
                    StatePanel(
                        title: hasKeyword ? "没有匹配「\(query.keyword)」的办公电话" : "该校区暂无公开办公电话",
                        detail: "可以清除搜索关键词或切换到全部校区重试。",
                        icon: "magnifyingglass",
                        actionLabel: hasKeyword ? "清除搜索" : (campus != .all ? "全部校区" : nil),
                        secondaryActionLabel: (hasKeyword && campus != .all) ? "全部校区" : nil,
                        action: {
                            if hasKeyword { keyword = "" } else { campus = .all }
                        },
                        secondaryAction: (hasKeyword && campus != .all) ? { campus = .all } : nil
                    )
                } else if !results.query.keyword.isEmpty {
                    ForEach(results.matches) { office in
                        NavigationLink { PageScroll { officeCard(office.detail) }.navigationTitle(office.name) } label: {
                            directoryRow(office.title)
                        }.buttonStyle(.plain)
                    }
                } else {
                    if !results.colleges.isEmpty {
                        NavigationLink { unitList(results.colleges) } label: { directoryRow("学院") }
                            .buttonStyle(.plain)
                    }
                    ForEach(results.otherUnits) { unit in unitLink(unit) }
                }
            }
            .opacity(isStale ? 0.65 : 1.0)
        } else if loadFailed {
            StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
        } else {
            PocketDelayedLoader(isLoading: true) { PocketListSkeleton(rows: 6) }
        }
    }

    private func directoryRow(_ title: String) -> some View {
        PocketCard(usesGlass: false) {
            HStack { Text(title).font(.headline); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                .contentShape(Rectangle())
        }
    }

    private func unitList(_ units: [OfficeDirectoryResults.Unit]) -> some View {
        PageScroll {
            LazyVStack(spacing: 12) {
                ForEach(units) { unit in unitLink(unit) }
            }
        }.navigationTitle("学院")
    }

    private func unitLink(_ unit: OfficeDirectoryResults.Unit) -> some View {
        NavigationLink {
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !unit.introduction.isEmpty {
                        Text(unit.introduction).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(unit.offices) { office in
                        NavigationLink { PageScroll { officeCard(office.detail) }.navigationTitle(office.name) } label: { directoryRow(office.name) }
                            .buttonStyle(.plain)
                    }
                    Text("资料来自官网，信息可能变更。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle(unit.name)
        } label: { directoryRow(unit.name) }.buttonStyle(.plain)
    }

    private func officeCard(_ office: DirectoryOffice) -> some View {
        PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: PocketStyle.Space.md) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(office.unit).font(.headline)
                        if office.campus == "all" {
                            Text("两校区通用")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        if !office.category.isEmpty {
                            Text(office.category)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if office.name != office.unit { Text(office.name).font(.subheadline) }
                }

                if !office.duties.isEmpty || !office.consultations.isEmpty || !office.region.isEmpty || !office.address.isEmpty || !office.email.isEmpty || (office.mapTarget != nil && openMapTarget != nil) {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        if !office.duties.isEmpty {
                            Text(office.duties)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if !office.consultations.isEmpty {
                            Text(office.consultations.joined(separator: "、"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if !office.region.isEmpty { Text(office.region).font(.footnote).foregroundStyle(.secondary) }
                        if !office.address.isEmpty { Label(office.address, systemImage: "mappin").font(.subheadline) }
                        if !office.email.isEmpty { Label(office.email, systemImage: "envelope").font(.subheadline) }
                        if let target = office.mapTarget, let openMapTarget {
                            Button {
                                let choice: CampusChoice = target.campus == "gzk" ? .guzhenkou : .tangdaowan
                                openMapTarget(choice, target.placeId, target.name)
                            } label: {
                                Label("在校园地图查看（\(target.name)）", systemImage: "map")
                            }
                            .pocketSecondaryButton()
                        }
                    }
                }

                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if office.phones.isEmpty {
                        Text("暂未公开办公电话，请参考地址、职责或官网来源")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(office.phones.enumerated()), id: \.offset) { _, phone in
                            VStack(alignment: .leading, spacing: 6) {
                                VStack(alignment: .leading) {
                                    Text(phone.number).monospacedDigit()
                                    if !phone.label.isEmpty { Text(phone.label).font(.caption).foregroundStyle(.secondary) }
                                }
                                ViewThatFits(in: .horizontal) {
                                    phoneActions(phone, vertical: false)
                                    phoneActions(phone, vertical: true)
                                }
                            }
                        }
                    }
                    if !office.checkedOn.isEmpty {
                        Text("资料核对：\(office.checkedOn)").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(office.sources.enumerated()), id: \.offset) { index, source in
                        if let url = URL(string: source) {
                            Link("官网来源 \(index + 1)", destination: url).font(.footnote)
                        }
                    }
                }
            }
        }
    }

    private func phoneActions(_ phone: DirectoryPhone, vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if let url = URL(string: "tel:" + phone.number.filter { $0.isNumber }) {
                Link(destination: url) { Label("拨号", systemImage: "phone") }
                    .fixedSize(horizontal: !vertical, vertical: false)
                    .accessibilityLabel("拨打\(phone.number)")
            }
            Button {
                UIPasteboard.general.string = phone.number
                PocketHaptics.success()
                toastCenter.showStatus("已复制电话 \(phone.number)", icon: "doc.on.doc")
            } label: {
                Label("复制", systemImage: "doc.on.doc")
            }
            .fixedSize(horizontal: !vertical, vertical: false)
            .accessibilityLabel("复制\(phone.number)")
        }
        .pocketSecondaryButton()
    }
}
