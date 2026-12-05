import SwiftUI
import UPCPocketKit

struct FacultyDirectorySection: View {
    @State private var collegeID = ""
    @State private var keyword = ""

    private static let directory: FacultyDirectory? = {
        guard let url = Bundle.main.url(forResource: "FacultyData", withExtension: "json"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return FacultyDirectory.companion.parse(raw: raw)
    }()

    var body: some View {
        if let directory = Self.directory {
            PocketCard {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("学院", selection: $collegeID) {
                        Text("全部学院").tag("")
                        ForEach(directory.colleges, id: \.collegeId) { college in
                            Text(college.collegeName).tag(college.collegeId)
                        }
                    }
                    .pickerStyle(.menu)
                    TextField("搜索姓名、拼音、部门或职称", text: $keyword)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("公开教师资料 · 核对于 \(directory.checkedOn)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let college = directory.colleges.first(where: { $0.collegeId == collegeID }),
               let url = URL(string: college.officialRosterUrl) {
                Link(destination: url) {
                    Label("\(college.shortName)官网师资名录", systemImage: "arrow.up.right.square")
                }
                .font(.subheadline)
                if college.faculty.isEmpty {
                    StatePanel(title: "请查看学院官网", detail: "该学院的教师列表由官网提供。", icon: "building.columns")
                } else {
                    matches(in: directory)
                }
            } else if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                matches(in: directory)
            } else {
                StatePanel(title: "查找教师", detail: "输入姓名或拼音，或选择学院浏览公开名录。", icon: "person.text.rectangle")
            }
        } else {
            StatePanel(title: "教师名录无法读取", detail: "随应用提供的离线资料不可用。", icon: "exclamationmark.circle")
        }
    }

    @ViewBuilder
    private func matches(in directory: FacultyDirectory) -> some View {
        let matches = directory.search(collegeId: collegeID.isEmpty ? nil : collegeID, keyword: keyword)
        if matches.isEmpty {
            StatePanel(title: "未找到教师", detail: "试试其他关键词或学院。", icon: "magnifyingglass")
        } else {
            ForEach(matches, id: \.person.facultyId) { match in
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(match.person.name).font(.headline)
                        Text([match.college.shortName, match.person.department, match.person.title]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let address = match.person.officialProfileUrl, let url = URL(string: address) {
                            Link(destination: url) {
                                Label("教师官网主页", systemImage: "arrow.up.right.square")
                            }
                            .font(.subheadline)
                            .accessibilityLabel("\(match.person.name)的官网主页")
                        }
                    }
                }
            }
        }
    }
}
