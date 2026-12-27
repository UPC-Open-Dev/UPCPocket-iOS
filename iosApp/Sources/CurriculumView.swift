import SwiftUI

struct CurriculumView: View {
    @Environment(SchoolAccountModel.self) private var account
    let grades: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let openGrades: () -> Void
    let openCourseEval: ((String, Bool) -> Void)?
    @State private var catalog: CurriculumCatalog?
    @State private var loadFailed = false
    @State private var cohort = ""
    @State private var college = ""
    @State private var query = ""

    @State private var directory: Directory?
    @State private var directoryFailure: Query?

    private struct Query: Equatable {
        let text: String
        let cohort: String?
        let college: String?
    }

    private struct Directory {
        let query: Query
        var rows: [CurriculumCatalog.Entry]
        var nextShard: Int?
    }

    private var directoryQuery: Query {
        Query(text: query.trimmingCharacters(in: .whitespacesAndNewlines),
              cohort: cohort.isEmpty ? nil : cohort, college: college.isEmpty ? nil : college)
    }

    @MainActor
    init(
        grades: GradesModel? = nil,
        curriculumTarget: CurriculumTargetStore? = nil,
        openGrades: @escaping () -> Void = {},
        openCourseEval: ((String, Bool) -> Void)? = nil
    ) {
        self.grades = grades ?? GradesModel()
        self.curriculumTarget = curriculumTarget ?? CurriculumTargetStore()
        self.openGrades = openGrades
        self.openCourseEval = openCourseEval
    }

    var body: some View {
        PageScroll(maxWidth: 820) {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let catalog {
                    if curriculumTarget.target != nil {
                        PocketCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("我的培养方案进度").font(.headline)
                                CurriculumProgressSummaryView(
                                    targetStore: curriculumTarget,
                                    gradesModel: grades,
                                    catalog: catalog,
                                    onOpenGrades: openGrades
                                )
                            }
                        }
                    }
                    let selected = catalog.index.cohorts.first { $0.id == cohort }
                    let request = directoryQuery
                    filters(catalog, selected: selected)
                    if directoryFailure == request {
                        StatePanel(title: "培养方案无法读取", detail: "随应用提供的离线资料不可用。", icon: "exclamationmark.circle")
                    } else if let directory, directory.query == request {
                        if directory.rows.isEmpty && directory.nextShard == nil {
                            StatePanel(title: "没有匹配的专业", detail: "试试专业名称、代码，或切换年级和学院。", icon: "magnifyingglass")
                        }
                        ForEach(directory.rows) { entry in
                            majorLink(entry, catalog: catalog)
                        }
                        if let next = directory.nextShard {
                            ProgressView()
                                .task(id: next) { await loadPage(request, from: next, in: catalog) }
                        }
                    } else {
                        BusyPanel(title: "读取离线培养方案")
                    }
                } else if loadFailed {
                    StatePanel(title: "培养方案无法读取", detail: "随应用提供的离线资料不可用。", icon: "exclamationmark.circle")
                } else {
                    BusyPanel(title: "读取离线培养方案")
                }
            }
        }
        .navigationTitle("公开培养方案")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            curriculumTarget.restore(account: account)
            grades.restore(account: account)
            guard catalog == nil else { return }
            do {
                let loaded = try await CurriculumCatalog.openAsync()
                if !Task.isCancelled { catalog = loaded }
            }
            catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
        .task(id: catalog == nil ? nil : directoryQuery) {
            guard let catalog else { return }
            let request = directoryQuery
            if directory?.query == request { return }
            if !request.text.isEmpty { try? await Task.sleep(for: .milliseconds(160)) }
            guard !Task.isCancelled else { return }
            await loadPage(request, from: 0, in: catalog)
        }
        .onChange(of: account.revision) { _, _ in
            curriculumTarget.restore(account: account)
            grades.restore(account: account)
        }
    }

    private func loadPage(_ request: Query, from offset: Int, in catalog: CurriculumCatalog) async {
        do {
            let page = try await catalog.directoryPage(query: request.text, cohort: request.cohort,
                                                       college: request.college, from: offset)
            guard !Task.isCancelled, directoryQuery == request else { return }
            if offset == 0 {
                directory = Directory(query: request, rows: page.entries, nextShard: page.nextShard)
            } else if var current = directory, current.query == request, current.nextShard == offset {
                let previousIDs = Set(current.rows.map(\.id))
                guard page.entries.allSatisfy({ !previousIDs.contains($0.id) }) else {
                    throw CurriculumCatalog.LoadError.invalidData
                }
                current.rows.append(contentsOf: page.entries)
                current.nextShard = page.nextShard
                directory = current
            }
            directoryFailure = nil
        } catch {
            if !Task.isCancelled, directoryQuery == request { directoryFailure = request }
        }
    }

    private func majorLink(_ entry: CurriculumCatalog.Entry, catalog: CurriculumCatalog) -> some View {
        NavigationLink {
            CurriculumMajorView(
                catalog: catalog,
                entry: entry,
                grades: grades,
                curriculumTarget: curriculumTarget,
                openGrades: openGrades,
                openCourseEval: openCourseEval
            )
        } label: {
            PocketCard(usesGlass: false) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.major.majorName).font(.headline)
                        Text("\(entry.cohort) 级 · \(entry.college.collegeName) · \(entry.major.programType)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func filters(_ catalog: CurriculumCatalog, selected: CurriculumCatalog.Cohort?) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField("搜索专业、代码或学院", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("年级", selection: $cohort) {
                    Text("全部年级").tag("")
                    ForEach(catalog.index.cohorts) { Text($0.label).tag($0.id) }
                }
                .accessibilityIdentifier("curriculum.cohort")
                .onChange(of: cohort) { _, _ in college = "" }
                if let selected {
                    Picker("学院", selection: $college) {
                        Text("全部学院").tag("")
                        ForEach(selected.colleges) { Text($0.collegeName).tag($0.id) }
                    }
                    Text(selected.coverageNote).font(.footnote).foregroundStyle(.secondary)
                    ForEach(selected.externalLinks ?? []) { link in
                        if let url = CurriculumCatalog.officialURL(link.officialUrl) {
                            Link("\(link.collegeName)官网方案", destination: url)
                            if let note = link.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                }
                ForEach(selected.map { [$0] } ?? catalog.index.cohorts) { item in
                    if catalog.index.generalElectiveFiles[item.id] != nil {
                        NavigationLink("\(item.id) 级通识选修目录") {
                            CurriculumElectivesView(catalog: catalog, cohort: item.id)
                        }
                    }
                }
                Text("资料核对于 \(catalog.index.checkedOn)。\(catalog.index.disclaimer)。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct CurriculumMajorView: View {
    @Environment(SchoolAccountModel.self) private var account
    let catalog: CurriculumCatalog
    let entry: CurriculumCatalog.Entry
    let grades: GradesModel
    let curriculumTarget: CurriculumTargetStore
    let openGrades: (() -> Void)?
    let openCourseEval: ((String, Bool) -> Void)?
    @State private var detail: CurriculumCatalog.Detail?
    @State private var availableSemesters: [String] = []
    @State private var names: CurriculumCatalog.CourseNames?
    @State private var detailFailed = false
    @State private var query = ""
    @State private var semester = ""
    @State private var kind = ""
    @State private var selectedDirection: String?
    @State private var saveFailed = false
    @State private var saveSucceeded = false

    init(
        catalog: CurriculumCatalog,
        entry: CurriculumCatalog.Entry,
        grades: GradesModel,
        curriculumTarget: CurriculumTargetStore,
        openGrades: (() -> Void)? = nil,
        openCourseEval: ((String, Bool) -> Void)? = nil
    ) {
        self.catalog = catalog
        self.entry = entry
        self.grades = grades
        self.curriculumTarget = curriculumTarget
        self.openGrades = openGrades
        self.openCourseEval = openCourseEval
        _selectedDirection = State(initialValue: curriculumTarget.target.flatMap { $0.matches(entry) ? $0.directionCode : nil })
    }

    private var major: CurriculumCatalog.Major { entry.major }
    private var source: CurriculumCatalog.Source? { catalog.index.sources.first { $0.sourceId == major.sourceId } }

    var body: some View {
        PageScroll(maxWidth: 820) {
            LazyVStack(alignment: .leading, spacing: 14) {
                summary
                targetCard
                if let detail {
                    if !detail.sections.isEmpty {
                        PocketCard {
                            DisclosureGroup("培养目标与要求") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(detail.sections) { section in
                                        Text(section.title).font(.headline)
                                        lines(section.paragraphs + section.bullets)
                                    }
                                }
                                .padding(.top, 8)
                            }
                        }
                    }
                    courses(detail)
                } else if detailFailed {
                    StatePanel(title: "课程明细无法读取", detail: "可在上方打开官方原文核对。", icon: "exclamationmark.circle")
                } else if major.detailRef == nil {
                    StatePanel(title: "仅提供学分概览", detail: "未收录的课程明细请查官方原文。")
                }
            }
        }
        .navigationTitle(major.majorName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            curriculumTarget.restore(account: account)
            grades.restore(account: account)
            syncDirectionFromTarget()
            guard detail == nil else { return }
            do {
                if let result = try await catalog.detailAsync(for: major), !Task.isCancelled {
                    availableSemesters = Set(result.0.courseGroups.flatMap { $0.courses.flatMap(\.semesters) }).sorted {
                        $0.localizedStandardCompare($1) == .orderedAscending
                    }
                    detail = result.0
                    names = result.1
                    syncDirectionFromTarget()
                }
            } catch {
                if !Task.isCancelled { detailFailed = true }
            }
        }
        .onChange(of: curriculumTarget.target) { _, _ in
            syncDirectionFromTarget()
        }
    }

    private func syncDirectionFromTarget() {
        selectedDirection = curriculumTarget.target.flatMap { $0.matches(entry) ? $0.directionCode : nil }
    }

    private var targetCard: some View {
        let target = curriculumTarget.target
        let isCurrent = target?.matches(entry) == true
        let isSelectedSame = isCurrent && target?.directionCode == selectedDirection
        return PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("培养方案目标").font(.headline)
                if let detail, !detail.directions.isEmpty {
                    Text("选择专业方向（可选）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach(detail.directions) { dir in
                        Button {
                            selectedDirection = (selectedDirection == dir.code) ? nil : dir.code
                            saveSucceeded = false
                            saveFailed = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selectedDirection == dir.code ? "checkmark.circle.fill" : "circle")
                                Text(dir.name)
                            }
                        }
                        .pocketSecondaryButton()
                        .accessibilityAddTraits(selectedDirection == dir.code ? .isSelected : [])
                    }
                }
                HStack(spacing: 12) {
                    Button(isSelectedSame ? "已设为目标" : "设为目标") {
                        do {
                            try curriculumTarget.save(
                                cohort: entry.cohort,
                                collegeId: entry.college.id,
                                majorId: major.majorId,
                                directionCode: selectedDirection,
                                account: account
                            )
                            saveSucceeded = true
                            saveFailed = false
                        } catch {
                            saveSucceeded = false
                            saveFailed = true
                        }
                    }
                    .pocketPrimaryButton()
                    .disabled(account.isChanging)
                    if isCurrent {
                        Button("清除目标", role: .destructive) {
                            try? curriculumTarget.clear()
                            saveSucceeded = false
                            saveFailed = false
                        }
                        .pocketSecondaryButton(tint: .red)
                    }
                }
                if saveFailed {
                    Text("目标保存失败，请重试")
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else if saveSucceeded {
                    Text("目标已保存")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
                if isCurrent {
                    Divider()
                    CurriculumProgressSummaryView(
                        targetStore: curriculumTarget,
                        gradesModel: grades,
                        catalog: catalog,
                        compactHeader: true,
                        showSelectionButton: false,
                        onOpenGrades: openGrades
                    )
                }
            }
        }
    }

    private var summary: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(entry.cohort) 级 · \(entry.college.collegeName)").font(.subheadline)
                Text([major.majorCode, major.degreeType, major.studyYears].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
                Text(major.graduationMinCredits.map { "毕业最低 \($0) 学分" } ?? "毕业最低学分待核对")
                    .font(.title3.bold())
                if major.verificationStatus != "verified" {
                    Label("部分数据待核对", systemImage: "exclamationmark.triangle").font(.footnote)
                }
                if let url = source?.pageURL(major.pdfPage) {
                    Link("查看官方原文 · PDF 第 \(major.pdfPage) 页", destination: url)
                }
                if !major.additiveModules.isEmpty {
                    Divider()
                    Text("毕业学分构成").font(.headline)
                    ForEach(Array(major.additiveModules.enumerated()), id: \.offset) { _, module in
                        Text("\(module.name)：\(module.minCredits.map { "\($0) 学分" } ?? "原文未标注")")
                        if let note = module.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if !major.nonAdditiveStats.isEmpty {
                    Text("重叠统计（不重复加到毕业总学分）").font(.headline)
                    ForEach(Array(major.nonAdditiveStats.enumerated()), id: \.offset) { _, stat in
                        Text("\(stat.name)：\(stat.credits ?? "原文未标注")").font(.subheadline)
                        if let note = stat.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if let second = major.secondClassroom { Text(second.ruleText).font(.subheadline) }
                lines([major.verificationNote].compactMap { $0 } + major.trackRules + major.notes)
            }
        }
    }

    private func courses(_ detail: CurriculumCatalog.Detail) -> some View {
        let semesters = availableSemesters
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = detail.courseGroups.map { ($0, $0.courses.filter { matches($0, term: term) }) }
        let hasFilter = !term.isEmpty || !semester.isEmpty || !kind.isEmpty
        return Group {
            PocketCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("课程明细").font(.headline)
                    TextField("搜索课程名或课程代码", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("学期", selection: $semester) {
                        Text("全部").tag("")
                        ForEach(semesters, id: \.self) { Text(CurriculumCatalog.Course.semesterLabel($0)).tag($0) }
                    }
                    Picker("课程类型", selection: $kind) {
                        Text("全部").tag("")
                        Text("必修").tag("required")
                        Text("选修").tag("elective")
                        Text("实践").tag("practice")
                        Text("核心").tag("core")
                    }
                    lines(detail.detailNotes + detail.conflicts.map(\.description))
                }
            }
            if filtered.allSatisfy({ $0.1.isEmpty }) {
                StatePanel(title: hasFilter ? "没有匹配的课程" : "没有收录课程明细",
                           detail: hasFilter ? "换个关键词或筛选条件试试。" : "可在上方打开官方原文。", icon: "magnifyingglass")
            }
            ForEach(filtered.indices, id: \.self) { index in
                let (group, items) = filtered[index]
                if !items.isEmpty || (!hasFilter && group.selectionRule != nil) {
                    PocketCard(usesGlass: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title).font(.headline)
                            if let credits = group.minCredits { Text("最低 \(credits) 学分").font(.footnote) }
                            if let rule = group.selectionRule { Text(rule).font(.footnote).foregroundStyle(.secondary) }
                            ForEach(items) { item in
                                Divider()
                                let title = name(item)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(title).font(.subheadline.weight(.medium))
                                    Text([item.courseCode, item.credits.map { "\($0) 学分" }, item.semesterDescription,
                                          (item.required ?? true) ? "必修" : "选修"]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if let weeks = item.weeksText { Text("原表周数：\(weeks)").font(.footnote) }
                                    else if let hours = item.totalHours { Text("原表学时：\(hours)").font(.footnote) }
                                    if let note = item.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                                    if let url = source?.pageURL(item.pdfPage) {
                                        Link("核对 PDF 第 \(item.pdfPage) 页", destination: url).font(.footnote)
                                    }
                                    if let openCourseEval, !title.isEmpty, title != "原表未标注课程名" {
                                        Button {
                                            openCourseEval(title, true)
                                        } label: {
                                            Label("查课程评价", systemImage: "star.bubble")
                                                .font(.footnote)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func name(_ item: CurriculumCatalog.Course) -> String {
        let code = item.courseCode ?? ""
        return item.nameOverride ?? names?.courses[code]?.first ?? (code.isEmpty ? "原表未标注课程名" : code)
    }

    private func matches(_ item: CurriculumCatalog.Course) -> Bool {
        matches(item, term: query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func matches(_ item: CurriculumCatalog.Course, term: String) -> Bool {
        if !semester.isEmpty && !item.semesters.contains(semester) { return false }
        switch kind {
        case "required" where !(item.required ?? true): return false
        case "elective" where item.required ?? true: return false
        case "practice" where item.isPractice != true: return false
        case "core" where item.isCore != true: return false
        default: break
        }
        let english = item.englishNameOverride ?? names?.courses[item.courseCode ?? ""]?.dropFirst().first
        return term.isEmpty || [name(item), item.courseCode, english].compactMap { $0 }
            .contains { $0.localizedCaseInsensitiveContains(term) }
    }

    private func lines(_ strings: [String]) -> some View {
        ForEach(Array(strings.enumerated()), id: \.offset) { _, line in
            Text(line).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct CurriculumElectivesView: View {
    let catalog: CurriculumCatalog
    let cohort: String
    @State private var result: CurriculumCatalog.Electives?
    @State private var failed = false
    @State private var query = ""

    var body: some View {
        PageScroll(maxWidth: 820) {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let result {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("搜索通识选修课程", text: $query).textFieldStyle(.roundedBorder)
                            Text(result.snapshotNotice).font(.footnote).foregroundStyle(.secondary)
                            if let url = CurriculumCatalog.officialURL(result.officialUrl) {
                                Link("查看官方原文", destination: url)
                            }
                        }
                    }
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filtered = result.modules.map { module in
                        (module, module.courses.filter {
                            term.isEmpty || $0.courseName.localizedCaseInsensitiveContains(term)
                                || $0.courseCode.localizedCaseInsensitiveContains(term)
                        })
                    }.filter { !$0.1.isEmpty }
                    if filtered.isEmpty {
                        StatePanel(title: "没有匹配的通识选修课", detail: "试试课程名或课程代码。", icon: "magnifyingglass")
                    }
                    ForEach(filtered.indices, id: \.self) { index in
                        let (module, courses) = filtered[index]
                        PocketCard(usesGlass: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(module.moduleName).font(.headline)
                                ForEach(Array(courses.enumerated()), id: \.offset) { _, course in
                                    Text(course.courseName).font(.subheadline.weight(.medium))
                                    Text([course.courseCode, course.credits.map { "\($0) 学分" }, course.semesterRaw]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else if failed {
                    StatePanel(title: "通识选修目录无法读取", detail: "该年级的随包资料不可用。")
                } else {
                    BusyPanel(title: "读取离线通识选修目录")
                }
            }
        }
        .navigationTitle("\(cohort) 级通识选修")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard result == nil else { return }
            do {
                result = try await catalog.electivesAsync(for: cohort)
                if !Task.isCancelled { failed = result == nil }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
