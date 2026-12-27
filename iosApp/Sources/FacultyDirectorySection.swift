import SwiftUI
import UPCPocketKit

private struct FacultyDirectoryQuery: Equatable, Sendable {
    let collegeID: String
    let keyword: String
}

private struct FacultyDirectoryResults: Sendable {
    struct College: Identifiable, Sendable {
        let id: String
        let name: String
        let shortName: String
        let officialRosterURL: URL?
        let hasFaculty: Bool
    }

    struct Match: Identifiable, Sendable {
        let id: String
        let name: String
        let affiliation: String
        let officialProfileURL: URL?
    }

    let query: FacultyDirectoryQuery
    let checkedOn: String
    let colleges: [College]
    let matches: [Match]
}

private actor FacultyDirectoryStore {
    static let shared = FacultyDirectoryStore()
    private var directory: FacultyDirectory?
    private var colleges: [FacultyDirectoryResults.College] = []

    func results(for query: FacultyDirectoryQuery) -> FacultyDirectoryResults? {
        guard !Task.isCancelled, let directory = load() else { return nil }
        let matches: [FacultyDirectoryResults.Match]
        if query.collegeID.isEmpty && query.keyword.isEmpty {
            matches = []
        } else {
            matches = directory.search(collegeId: query.collegeID.isEmpty ? nil : query.collegeID, keyword: query.keyword)
                .map { match in
                    let person = match.person
                    return FacultyDirectoryResults.Match(
                        id: person.facultyId,
                        name: person.name,
                        affiliation: [match.college.shortName, person.department, person.title]
                            .filter { !$0.isEmpty }.joined(separator: " · "),
                        officialProfileURL: person.officialProfileUrl.flatMap { URL(string: $0) }
                    )
                }
        }
        return FacultyDirectoryResults(query: query, checkedOn: directory.checkedOn, colleges: colleges, matches: matches)
    }

    private func load() -> FacultyDirectory? {
        if let directory { return directory }
        guard let raw = try? BundledJSONLoader.string(named: "FacultyData"),
              let parsed = FacultyDirectory.companion.parse(raw: raw) else { return nil }
        colleges = parsed.colleges.map { college in
            FacultyDirectoryResults.College(id: college.collegeId, name: college.collegeName,
                                            shortName: college.shortName, officialRosterURL: URL(string: college.officialRosterUrl),
                                            hasFaculty: !college.faculty.isEmpty)
        }
        directory = parsed
        return parsed
    }
}

struct FacultyDirectorySection: View {
    var openCourseEval: ((String, Bool) -> Void)? = nil
    @State private var collegeID = ""
    @State private var keyword = ""
    @State private var results: FacultyDirectoryResults?
    @State private var loadFailed = false

    var body: some View {
        let query = FacultyDirectoryQuery(collegeID: collegeID, keyword: keyword.trimmingCharacters(in: .whitespacesAndNewlines))
        Section {
            if let results {
                filters(results)
                if let college = results.colleges.first(where: { $0.id == collegeID }), let url = college.officialRosterURL {
                    Link(destination: url) {
                        Label("\(college.shortName)官网师资名录", systemImage: "arrow.up.right.square")
                    }
                    .font(.subheadline)
                    if college.hasFaculty {
                        matches(results, for: query)
                    } else {
                        StatePanel(title: "请查看学院官网", detail: "该学院的教师列表由官网提供。", icon: "building.columns")
                    }
                } else if !query.keyword.isEmpty {
                    matches(results, for: query)
                } else {
                    StatePanel(title: "查找教师", detail: "输入姓名或拼音，或选择学院浏览公开名录。", icon: "person.text.rectangle")
                }
            } else if loadFailed {
                StatePanel(title: "教师名录无法读取", detail: "随应用提供的离线资料不可用。", icon: "exclamationmark.circle")
            } else {
                PocketDelayedLoader(isLoading: true) { PocketListSkeleton(rows: 5) }
            }
        }
        .task(id: query) {
            guard results?.query != query else { return }
            if !query.keyword.isEmpty { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            let loaded = await FacultyDirectoryStore.shared.results(for: query)
            guard !Task.isCancelled else { return }
            results = loaded
            loadFailed = loaded == nil
        }
    }

    private func filters(_ results: FacultyDirectoryResults) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                Picker("学院", selection: $collegeID) {
                    Text("全部学院").tag("")
                    ForEach(results.colleges) { college in
                        Text(college.name).tag(college.id)
                    }
                }
                .pickerStyle(.menu)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索姓名、拼音或职称", text: $keyword)
                        .lineLimit(1)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .accessibilityLabel("搜索姓名、拼音、部门或职称")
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
                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                Text("公开教师资料 · 核对于 \(results.checkedOn)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func matches(_ results: FacultyDirectoryResults, for query: FacultyDirectoryQuery) -> some View {
        let isStale = results.query != query
        if results.matches.isEmpty && !isStale {
            StatePanel(
                title: "未找到匹配的教师",
                detail: "试试其他姓名、拼音或清除当前筛选。",
                icon: "magnifyingglass",
                actionLabel: (!keyword.isEmpty || !collegeID.isEmpty) ? "清除筛选" : nil
            ) {
                keyword = ""
                collegeID = ""
            }
        } else {
            VStack(spacing: PocketStyle.Space.sm) {
                ForEach(results.matches) { match in
                    PocketCard(usesGlass: false) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(match.name).font(.headline)
                            Text(match.affiliation)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                if let url = match.officialProfileURL {
                                    Link(destination: url) {
                                        Label("教师官网主页", systemImage: "arrow.up.right.square")
                                    }
                                    .font(.subheadline)
                                    .accessibilityLabel("\(match.name)的官网主页")
                                }
                                if let openCourseEval {
                                    Button {
                                        openCourseEval(match.name, false)
                                    } label: {
                                        Label("查课程评价", systemImage: "star.bubble")
                                    }
                                    .font(.subheadline)
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
            .opacity(isStale ? 0.65 : 1.0)
        }
    }
}
