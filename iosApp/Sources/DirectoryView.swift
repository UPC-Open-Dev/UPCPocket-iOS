import SwiftUI
import UIKit
import UPCPocketKit

private enum CampusDirectoryStore {
    private struct SendableBox: @unchecked Sendable {
        let value: CampusDirectory?
    }

    private final class DirectoryCache: @unchecked Sendable {
        let lock = NSLock()
        var value: CampusDirectory?
    }

    private static let cache = DirectoryCache()

    static func cached() -> CampusDirectory? {
        cache.lock.withLock { cache.value }
    }

    private static func loadSynchronously() -> CampusDirectory? {
        if let cached = cached() { return cached }
        guard let raw = try? BundledJSONLoader.string(named: "DirectoryData"),
              let parsed = CampusDirectory.companion.parse(raw: raw) else { return nil }
        cache.lock.withLock {
            if cache.value == nil { cache.value = parsed }
        }
        return cached()
    }

    static func loadAsync() async -> CampusDirectory? {
        if let cached = cached() { return cached }
        let boxed = await Task.detached(priority: .userInitiated) {
            SendableBox(value: Self.loadSynchronously())
        }.value
        return boxed.value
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
    @State private var directory: CampusDirectory?
    @State private var loadFailed = false
    private let openMapTarget: ((CampusChoice, String, String) -> Void)?

    private struct OfficeResults {
        let matches: [DirectoryOffice]
        let colleges: [DirectoryUnit]
        let otherUnits: [DirectoryUnit]
    }

    @State private var officeResults: OfficeResults?

    init(preferredCampus: CampusChoice, openMapTarget: ((CampusChoice, String, String) -> Void)? = nil) {
        let initialCampus: CampusFilter = preferredCampus == .tangdaowan ? .tangdaowan : .guzhenkou
        let cached = CampusDirectoryStore.cached()
        _campus = State(initialValue: initialCampus)
        _directory = State(initialValue: cached)
        _officeResults = State(initialValue: cached.map { Self.makeOfficeResults(directory: $0, campus: initialCampus, keyword: "") })
        self.openMapTarget = openMapTarget
    }

    var body: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("通讯录类别", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if section == .faculty { FacultyDirectorySection() } else { officeDirectory }
            }
        }
        .navigationTitle("校园通讯录")
        .task {
            guard directory == nil else { return }
            let loaded = await CampusDirectoryStore.loadAsync()
            directory = loaded
            officeResults = loaded.map { Self.makeOfficeResults(directory: $0, campus: campus, keyword: keyword) }
            loadFailed = loaded == nil
        }
        .onChange(of: campus) { _, newCampus in
            if let directory {
                officeResults = Self.makeOfficeResults(directory: directory, campus: newCampus, keyword: keyword)
            }
        }
        .onChange(of: keyword) { _, newKeyword in
            if let directory {
                officeResults = Self.makeOfficeResults(directory: directory, campus: campus, keyword: newKeyword)
            }
        }
    }

    private static func makeOfficeResults(directory: CampusDirectory, campus: CampusFilter, keyword: String) -> OfficeResults {
        let matches = directory.search(campus: campus.code, keyword: keyword)
        let ids = Set(matches.map(\.unitId))
        let units = directory.unitsForCampus(campus: campus.code).filter { ids.contains($0.id) }
        return OfficeResults(matches: matches, colleges: units.filter(\.college), otherUnits: units.filter { !$0.college })
    }

    @ViewBuilder private var officeDirectory: some View {
        TextField("搜索单位、事项、地址或电话", text: $keyword)
            .textFieldStyle(.roundedBorder)
        Picker("校区", selection: $campus) {
            ForEach(CampusFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("directory.campusFilter")
        if let directory {
            let results = officeResults ?? Self.makeOfficeResults(directory: directory, campus: campus, keyword: keyword)
            if results.colleges.isEmpty && results.otherUnits.isEmpty {
                StatePanel(title: "没有匹配的办公电话", detail: "试试其他关键词或校区。", icon: "magnifyingglass")
            } else if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(results.matches, id: \.id) { office in
                    NavigationLink { PageScroll { officeCard(office) }.navigationTitle(office.name) } label: {
                        directoryRow(office.name == office.unit ? office.name : "\(office.unit) · \(office.name)")
                    }.buttonStyle(.plain)
                }
            } else {
                if !results.colleges.isEmpty {
                    NavigationLink { unitList(results.colleges, directory: directory) } label: { directoryRow("学院") }
                        .buttonStyle(.plain)
                }
                ForEach(results.otherUnits, id: \.id) { unit in
                    unitLink(unit, directory: directory)
                }
            }
        } else if loadFailed {
            StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
        } else { BusyPanel(title: "正在读取通讯录") }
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
