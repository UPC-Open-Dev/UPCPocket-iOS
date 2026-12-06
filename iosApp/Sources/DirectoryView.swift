import SwiftUI
import UIKit
import UPCPocketKit

struct DirectoryView: View {
    private enum Section: String, CaseIterable {
        case offices = "办公单位"
        case faculty = "教师名录"
    }

    @State private var campus: CampusChoice
    @State private var keyword = ""
    @State private var section = Section.offices
    private let openMapTarget: ((CampusChoice, String, String) -> Void)?
    private static let directory: CampusDirectory? = {
        guard let url = Bundle.main.url(forResource: "DirectoryData", withExtension: "json"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return CampusDirectory.companion.parse(raw: raw)
    }()

    init(preferredCampus: CampusChoice, openMapTarget: ((CampusChoice, String, String) -> Void)? = nil) {
        _campus = State(initialValue: preferredCampus)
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
        if let directory = Self.directory {
            let offices = directory.search(campus: campus == .tangdaowan ? "tdw" : "gzk", keyword: keyword)
            if offices.isEmpty {
                StatePanel(title: "没有匹配的办公电话", detail: "试试其他关键词或校区。", icon: "magnifyingglass")
            } else {
                ForEach(offices, id: \.id) { office in
                    officeCard(office)
                }
            }
        } else {
            StatePanel(title: "通讯录无法读取", detail: "随应用提供的离线数据不可用，请更新或重新安装应用。", icon: "exclamationmark.circle")
        }
        Text("数据整理自 UPCPocket Android 校园通讯录（MIT），来源为各单位官网。")
            .font(.footnote).foregroundStyle(.secondary)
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
