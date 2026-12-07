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
        guard let url = Bundle.main.url(forResource: "DirectoryData", withExtension: "json"),
              let raw = try? String(contentsOf: url, encoding: .utf8),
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
    private enum Section: String, CaseIterable {
        case offices = "办公单位"
        case faculty = "教师名录"
    }

    @State private var campus: CampusChoice
    @State private var keyword = ""
    @State private var section = Section.offices
    @State private var directory: CampusDirectory?
    @State private var loadFailed = false
    @State private var filteredOffices: [DirectoryOffice] = []
    private let openMapTarget: ((CampusChoice, String, String) -> Void)?

    init(preferredCampus: CampusChoice, openMapTarget: ((CampusChoice, String, String) -> Void)? = nil) {
        _campus = State(initialValue: preferredCampus)
        let cached = CampusDirectoryStore.cached()
        _directory = State(initialValue: cached)
        let campusCode = preferredCampus == .tangdaowan ? "tdw" : "gzk"
        _filteredOffices = State(initialValue: cached?.search(campus: campusCode, keyword: "") ?? [])
        self.openMapTarget = openMapTarget
    }

    var body: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("通讯录类别", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if section == .faculty {
                    FacultyDirectorySection()
                } else {
                    officeDirectory
                }
            }
        }
        .navigationTitle("校园通讯录")
        .task {
            guard directory == nil else {
                refreshOffices()
                return
            }
            let loaded = await CampusDirectoryStore.loadAsync()
            guard !Task.isCancelled else { return }
            if let loaded {
                directory = loaded
                loadFailed = false
                refreshOffices()
            } else {
                loadFailed = true
            }
        }
        .onChange(of: campus) { _, _ in refreshOffices() }
        .onChange(of: keyword) { _, _ in refreshOffices() }
    }

    @ViewBuilder
    private var officeDirectory: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Picker("校区", selection: $campus) {
                    ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented)
                TextField("搜索单位、窗口、地址或电话", text: $keyword)
                    .textFieldStyle(.roundedBorder)
                Text("离线办公电话 · 信息可能变更，请以官网为准")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        if directory != nil {
            if filteredOffices.isEmpty {
                StatePanel(title: "没有匹配的办公电话", detail: "试试其他关键词或校区。", icon: "magnifyingglass")
            } else {
                ForEach(filteredOffices, id: \.id) { office in
                    officeCard(office)
                }
            }
        } else if loadFailed {
            StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
        } else {
            BusyPanel(title: "正在读取通讯录")
        }
        Text("数据整理自 UPCPocket Android 校园通讯录（MIT），来源为各单位官网。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func refreshOffices() {
        guard let directory else {
            filteredOffices = []
            return
        }
        let campusCode = campus == .tangdaowan ? "tdw" : "gzk"
        filteredOffices = directory.search(campus: campusCode, keyword: keyword)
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
                if !office.address.isEmpty { Label(office.address, systemImage: "mappin") }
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
                    ForEach(office.phones, id: \.number) { phone in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(phone.number).monospacedDigit()
                                if !phone.label.isEmpty { Text(phone.label).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if let url = URL(string: "tel:" + phone.number.filter { $0.isNumber }) {
                                Link(destination: url) { Label("拨号", systemImage: "phone") }
                            }
                            Button { UIPasteboard.general.string = phone.number } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                        }.pocketSecondaryButton()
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
