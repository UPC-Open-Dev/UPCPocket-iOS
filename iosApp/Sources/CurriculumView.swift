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
        let pendingNote = entry.major.verificationStatus != "verified" ? " · 含待核对备注" : ""
        return NavigationLink {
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
                        Text(entry.major.majorName).font(.headline).foregroundStyle(.primary)
                        Text("\(entry.cohort) 级 · \(entry.college.collegeName) · \(entry.major.programType)\(pendingNote)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func filters(_ catalog: CurriculumCatalog, selected: CurriculumCatalog.Cohort?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("搜索专业、代码或学院", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("搜索专业、代码或学院")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .overlay {
                PocketStyle.continuous(12)
                    .strokeBorder(Color.primary.opacity(0.24), lineWidth: 0.9)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    PocketChip(title: "全部年级", selected: cohort.isEmpty, horizontalPadding: 14) {
                        cohort = ""
                        college = ""
                    }
                    .accessibilityIdentifier("curriculum.cohort")
                    ForEach(catalog.index.cohorts) { item in
                        PocketChip(title: item.label, selected: cohort == item.id, horizontalPadding: 14) {
                            cohort = item.id
                            college = ""
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .scrollIndicators(.hidden)
            .pocketHorizontalScrollFade()

            if let selected {
                if !selected.colleges.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            PocketChip(title: "全部学院", selected: college.isEmpty, horizontalPadding: 12) {
                                college = ""
                            }
                            ForEach(selected.colleges) { item in
                                PocketChip(title: item.collegeName, selected: college == item.id, horizontalPadding: 12) {
                                    college = item.id
                                }
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .scrollIndicators(.hidden)
                    .pocketHorizontalScrollFade()
                }
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(selected.label)覆盖说明").font(.subheadline.weight(.semibold))
                        Text(selected.coverageNote).font(.footnote).foregroundStyle(.secondary)
                        ForEach(selected.externalLinks ?? []) { link in
                            if let url = CurriculumCatalog.officialURL(link.officialUrl) {
                                Link("\(link.collegeName)官网方案", destination: url).font(.footnote)
                                if let note = link.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        if catalog.index.generalElectiveFiles[selected.id] != nil {
                            NavigationLink("\(selected.id) 级通识选修目录") {
                                CurriculumElectivesView(catalog: catalog, cohort: selected.id)
                            }
                            .font(.footnote.weight(.medium))
                        }
                        Text("资料核对于 \(catalog.index.checkedOn)。\(catalog.index.disclaimer)。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("覆盖说明").font(.subheadline.weight(.semibold))
                        Text("资料核对于 \(catalog.index.checkedOn)。\(catalog.index.disclaimer)。")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(catalog.index.cohorts) { item in
                            if catalog.index.generalElectiveFiles[item.id] != nil {
                                NavigationLink("\(item.id) 级通识选修目录") {
                                    CurriculumElectivesView(catalog: catalog, cohort: item.id)
                                }
                                .font(.footnote.weight(.medium))
                            }
                        }
                    }
                }
            }
        }
    }
}

struct CurriculumMajorView: View {
    private enum DetailTab: String, CaseIterable {
        case courses, semesters, credits, notes
    }

    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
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
    @State private var detailTab: DetailTab = .courses
    @State private var expandedGroups: Set<String> = []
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
                PocketSegmentedControl(
                    [
                        .init(option: DetailTab.courses, title: "课程"),
                        .init(option: .semesters, title: "学期"),
                        .init(option: .credits, title: "学分"),
                        .init(option: .notes, title: "说明"),
                    ],
                    selection: $detailTab
                )
                switch detailTab {
                case .courses:
                    if let detail {
                        courses(detail)
                    } else if detailFailed {
                        StatePanel(title: "课程明细无法读取", detail: "可在右上角打开官方原文核对。", icon: "exclamationmark.circle")
                    } else if major.detailRef == nil {
                        StatePanel(title: "仅提供学分概览", detail: "未收录的课程明细请查官方原文。")
                    }
                case .semesters:
                    if let detail {
                        semesterBreakdown(detail)
                    } else {
                        StatePanel(title: "暂无分学期明细", detail: "可在右上角打开官方原文核对。")
                    }
                case .credits:
                    creditsBreakdown
                case .notes:
                    notesBreakdown
                }
            }
        }
        .navigationTitle(major.majorName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = source?.pageURL(major.pdfPage) {
                ToolbarItem(placement: .primaryAction) {
                    Link("核对原文", destination: url)
                        .font(.subheadline.weight(.medium))
                }
            }
        }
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
        return PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: 10) {
                Text("培养方案目标").font(.headline)
                if let detail, !detail.directions.isEmpty {
                    Text("选择专业方向（可选）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(detail.directions) { dir in
                            PocketChip(
                                title: dir.name,
                                selected: selectedDirection == dir.code,
                                horizontalPadding: 14
                            ) {
                                selectedDirection = (selectedDirection == dir.code) ? nil : dir.code
                                saveSucceeded = false
                                saveFailed = false
                            }
                        }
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
        let courseCount = detail?.courseGroups.reduce(0) { $0 + $1.courses.count } ?? 0
        let verified = major.verificationStatus == "verified"
        return PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: 10) {
                Text(major.majorName)
                    .font(.title2.weight(.bold))
                Text([
                    "\(entry.cohort) 级",
                    entry.college.collegeName,
                    major.programType,
                    major.majorCode.map { "代码 \($0)" },
                    major.studyYears.map { "学制 \($0)" },
                    major.degreeType,
                ].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("毕业最低总学分")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(major.graduationMinCredits.map { "\($0) 学分" } ?? "待核对")
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(appearance.resolvedAccentColor)
                    }
                    Spacer()
                    if courseCount > 0 {
                        Text("\(courseCount) 门课程")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08), in: Capsule())
                    }
                    HStack(spacing: 4) {
                        Image(systemName: verified ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2)
                        Text(verified ? "已核对" : "待核对")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(verified ? (scheme == .dark ? Color.white : appearance.resolvedAccentColor) : Color.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        verified
                            ? (scheme == .dark ? appearance.resolvedSelectionColor.opacity(0.65) : appearance.resolvedAccentColor.opacity(0.14))
                            : Color.orange.opacity(0.16),
                        in: Capsule()
                    )
                }
            }
        }
    }

    private var creditsBreakdown: some View {
        PocketCard(usesGlass: false) {
            VStack(alignment: .leading, spacing: 10) {
                if !major.additiveModules.isEmpty {
                    Text("毕业学分构成").font(.headline)
                    ForEach(Array(major.additiveModules.enumerated()), id: \.offset) { _, module in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(module.name)：\(module.minCredits.map { "\($0) 学分" } ?? "原文未标注")")
                                .font(.subheadline)
                            if let note = module.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if !major.nonAdditiveStats.isEmpty {
                    Divider()
                    Text("重叠统计（不重复加到毕业总学分）").font(.headline)
                    ForEach(Array(major.nonAdditiveStats.enumerated()), id: \.offset) { _, stat in
                        Text("\(stat.name)：\(stat.credits ?? "原文未标注")").font(.subheadline)
                        if let note = stat.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let second = major.secondClassroom {
                    Divider()
                    Text(second.ruleText).font(.subheadline)
                }
                if major.additiveModules.isEmpty && major.nonAdditiveStats.isEmpty && major.secondClassroom == nil {
                    Text("原文未提供单独学分构成说明。").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var notesBreakdown: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let detail, !detail.sections.isEmpty {
                PocketCard(usesGlass: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("培养目标与要求").font(.headline)
                        ForEach(detail.sections) { section in
                            Text(section.title).font(.subheadline.weight(.semibold))
                            lines(section.paragraphs + section.bullets)
                        }
                    }
                }
            }
            PocketCard(usesGlass: false) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("说明与备注").font(.headline)
                    let allLines = [major.verificationNote].compactMap { $0 } + major.trackRules + major.notes
                        + (detail?.detailNotes ?? []) + (detail?.conflicts.map(\.description) ?? [])
                    if allLines.isEmpty {
                        Text("暂无额外备注。").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        lines(allLines)
                    }
                }
            }
        }
    }

    private func semesterBreakdown(_ detail: CurriculumCatalog.Detail) -> some View {
        let grouped = Dictionary(grouping: detail.courseGroups.flatMap(\.courses)) { $0.semesters.first ?? "未标注学期" }
        let orderedKeys = grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return Group {
            if orderedKeys.isEmpty {
                StatePanel(title: "暂无分学期课程", detail: "可在右上角打开官方原文核对。")
            } else {
                ForEach(orderedKeys, id: \.self) { sem in
                    let items = grouped[sem] ?? []
                    PocketCard(usesGlass: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(sem == "未标注学期" ? sem : CurriculumCatalog.Course.semesterLabel(sem))
                                    .font(.headline)
                                Spacer()
                                Text("\(items.count) 门")
                                    .font(.caption)
                                    .foregroundStyle(appearance.resolvedAccentColor)
                            }
                            ForEach(items) { item in
                                Divider()
                                Text(name(item)).font(.subheadline.weight(.medium))
                                Text([item.courseCode, item.credits.map { "\($0) 学分" }, (item.required ?? true) ? "必修" : "选修"].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func courses(_ detail: CurriculumCatalog.Detail) -> some View {
        let semesters = availableSemesters
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = detail.courseGroups.map { ($0, $0.courses.filter { matches($0, term: term) }) }
        let hasFilter = !term.isEmpty || !semester.isEmpty || !kind.isEmpty
        return Group {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("搜本专业课程名称、编码或英文名", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .overlay {
                PocketStyle.continuous(12)
                    .strokeBorder(Color.primary.opacity(0.24), lineWidth: 0.9)
            }

            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                PocketChip(title: "必修", selected: kind == "required", horizontalPadding: 14) {
                    kind = kind == "required" ? "" : "required"
                }
                PocketChip(title: "选修", selected: kind == "elective", horizontalPadding: 14) {
                    kind = kind == "elective" ? "" : "elective"
                }
                PocketChip(title: "实践", selected: kind == "practice", horizontalPadding: 14) {
                    kind = kind == "practice" ? "" : "practice"
                }
                PocketChip(title: "核心课", selected: kind == "core", horizontalPadding: 14) {
                    kind = kind == "core" ? "" : "core"
                }
                if !semesters.isEmpty {
                    Menu {
                        Picker("学期", selection: $semester) {
                            Text("全部学期").tag("")
                            ForEach(semesters, id: \.self) {
                                Text(CurriculumCatalog.Course.semesterLabel($0)).tag($0)
                            }
                        }
                    } label: {
                        Text(semester.isEmpty ? "学期/方向" : CurriculumCatalog.Course.semesterLabel(semester))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(semester.isEmpty ? Color.primary : appearance.resolvedAccentColor)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .overlay {
                                Capsule().strokeBorder(
                                    semester.isEmpty ? Color.primary.opacity(scheme == .dark ? 0.16 : 0.12) : appearance.resolvedAccentColor.opacity(0.55),
                                    lineWidth: 0.8
                                )
                            }
                    }
                }
            }

            if filtered.allSatisfy({ $0.1.isEmpty }) {
                StatePanel(title: hasFilter ? "没有匹配的课程" : "没有收录课程明细",
                           detail: hasFilter ? "换个关键词或筛选条件试试。" : "可在右上角打开官方原文。", icon: "magnifyingglass")
            }
            ForEach(filtered.indices, id: \.self) { index in
                let (group, items) = filtered[index]
                if !items.isEmpty || (!hasFilter && group.selectionRule != nil) {
                    let isExpanded = hasFilter || expandedGroups.contains(group.groupId)
                    let summaryRight = [group.minCredits.map { "\($0) 学分" }, "\(items.count)门"].compactMap { $0 }.joined(separator: " · ")
                    let badgeLabel = group.scope == "minor" ? "辅修" : "主修"
                    PocketCard(usesGlass: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                if expandedGroups.contains(group.groupId) {
                                    expandedGroups.remove(group.groupId)
                                } else {
                                    expandedGroups.insert(group.groupId)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(badgeLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(appearance.resolvedSelectionColor, in: Capsule())
                                    Text(group.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 4)
                                    Text(summaryRight)
                                        .font(.caption.weight(.medium).monospacedDigit())
                                        .foregroundStyle(appearance.resolvedAccentColor)
                                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                if let rule = group.selectionRule {
                                    Text(rule).font(.footnote).foregroundStyle(.secondary)
                                }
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
