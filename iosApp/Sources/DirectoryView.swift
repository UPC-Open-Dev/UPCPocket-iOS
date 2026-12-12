import SwiftUI
import UIKit
import UPCPocketKit

private struct OfficeDirectoryQuery: Equatable, Sendable {
    let campus: String
    let keyword: String
}

// The Kotlin directory, units and offices expose immutable data.
private struct OfficeDirectoryResults: @unchecked Sendable {
    let query: OfficeDirectoryQuery
    let directory: CampusDirectory
    let matches: [DirectoryOffice]
    let colleges: [DirectoryUnit]
    let otherUnits: [DirectoryUnit]

    var isEmpty: Bool { matches.isEmpty && colleges.isEmpty && otherUnits.isEmpty }
}

private actor CampusDirectoryStore {
    static let shared = CampusDirectoryStore()
    private var directory: CampusDirectory?
    private var unitsByCampus: [String: [DirectoryUnit]] = [:]

    func results(for query: OfficeDirectoryQuery) -> OfficeDirectoryResults? {
        guard !Task.isCancelled, let directory = load() else { return nil }
        let units: [DirectoryUnit]
        if let cached = unitsByCampus[query.campus] {
            units = cached
        } else {
            units = directory.unitsForCampus(campus: query.campus)
            unitsByCampus[query.campus] = units
        }
        if query.keyword.isEmpty {
            return OfficeDirectoryResults(query: query, directory: directory, matches: [],
                                          colleges: units.filter(\.college), otherUnits: units.filter { !$0.college })
        }
        let matches = units.isEmpty ? [] : directory.search(campus: query.campus, keyword: query.keyword)
        return OfficeDirectoryResults(query: query, directory: directory, matches: matches, colleges: [], otherUnits: [])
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

    init(preferredCampus: CampusChoice, openMapTarget: ((CampusChoice, String, String) -> Void)? = nil) {
        _campus = State(initialValue: preferredCampus == .tangdaowan ? .tangdaowan : .guzhenkou)
        self.openMapTarget = openMapTarget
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
                if let query { officeDirectory(for: query) } else { FacultyDirectorySection() }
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
        TextField("搜索单位、事项、地址或电话", text: $keyword)
            .textFieldStyle(.roundedBorder)
        Picker("校区", selection: $campus) {
            ForEach(CampusFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("directory.campusFilter")
        if let results = officeResults, results.query == query {
            if results.isEmpty {
                StatePanel(title: "没有匹配的办公电话", detail: "试试其他关键词或校区。", icon: "magnifyingglass")
            } else if !query.keyword.isEmpty {
                ForEach(results.matches, id: \.id) { office in
                    NavigationLink { PageScroll { officeCard(office) }.navigationTitle(office.name) } label: {
                        directoryRow(office.name == office.unit ? office.name : "\(office.unit) · \(office.name)")
                    }.buttonStyle(.plain)
                }
            } else {
                if !results.colleges.isEmpty {
                    NavigationLink { unitList(results.colleges, directory: results.directory) } label: { directoryRow("学院") }
                        .buttonStyle(.plain)
                }
                ForEach(results.otherUnits, id: \.id) { unit in
                    unitLink(unit, directory: results.directory)
                }
            }
        } else if loadFailed {
            StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
        } else {
            BusyPanel(title: officeResults == nil ? "正在读取通讯录" : "正在搜索通讯录")
        }
    }

    private func directoryRow(_ title: String) -> some View {
        PocketCard(usesGlass: false) {
            HStack { Text(title).font(.headline); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                .contentShape(Rectangle())
        }
    }

    private func unitList(_ units: [DirectoryUnit], directory: CampusDirectory) -> some View {
        PageScroll {
            LazyVStack(spacing: 12) {
                ForEach(units, id: \.id) { unit in unitLink(unit, directory: directory) }
            }
        }.navigationTitle("学院")
    }

    private func unitLink(_ unit: DirectoryUnit, directory: CampusDirectory) -> some View {
        NavigationLink {
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !unit.introduction.isEmpty {
                        Text(unit.introduction).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(directory.officesForUnit(unitId: unit.id, campus: campus.code), id: \.id) { office in
                        NavigationLink { PageScroll { officeCard(office) }.navigationTitle(office.name) } label: { directoryRow(office.name) }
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
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(office.unit).font(.headline)
                    if office.campus == "all" {
                        Text("两校区通用")
                            .font(.caption.weight(.medium))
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
                if !office.address.isEmpty { Label(office.address, systemImage: "mappin") }
                if !office.email.isEmpty { Label(office.email, systemImage: "envelope") }
                if let target = office.mapTarget, let openMapTarget {
                    Button {
                        let choice: CampusChoice = target.campus == "gzk" ? .guzhenkou : .tangdaowan
                        openMapTarget(choice, target.placeId, target.name)
                    } label: {
                        Label("在校园地图查看（\(target.name)）", systemImage: "map")
                    }
                    .pocketSecondaryButton()
                }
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

    private func phoneActions(_ phone: DirectoryPhone, vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if let url = URL(string: "tel:" + phone.number.filter { $0.isNumber }) {
                Link(destination: url) { Label("拨号", systemImage: "phone") }
                    .fixedSize(horizontal: !vertical, vertical: false)
                    .accessibilityLabel("拨打\(phone.number)")
            }
            Button { UIPasteboard.general.string = phone.number } label: {
                Label("复制", systemImage: "doc.on.doc")
            }
            .fixedSize(horizontal: !vertical, vertical: false)
            .accessibilityLabel("复制\(phone.number)")
        }
        .pocketSecondaryButton()
    }
}
