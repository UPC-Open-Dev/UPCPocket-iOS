import Foundation
import Observation
import UPCPocketKit

enum ExamSection: String, CaseIterable, Identifiable {
    case arrangements = "考试安排"
    case inClass = "随堂考试"
    case level = "等级考试"
    case deferred = "缓考记录"

    var id: Self { self }
    var usesTerm: Bool { self != .level }
    var usesCategory: Bool { self == .arrangements || self == .inClass }

    var emptyTitle: String {
        switch self {
        case .arrangements: "暂无考试安排"
        case .inClass: "暂无随堂考试"
        case .level: "暂无等级考试成绩"
        case .deferred: "暂无缓考记录"
        }
    }
}

struct ExamChoice: Equatable, Identifiable {
    let id: String
    let title: String
    var selected = false
}

struct ExamRow: Equatable, Identifiable {
    let id: Int
    let title: String
    let details: [ExamInfo]

    init(id: Int, title: String, fields: [(String, String)]) {
        self.id = id
        self.title = title
        details = fields.compactMap { label, value in
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : ExamInfo(label: label, value: clean)
        }
    }

    init(id: Int, arrangement item: JwxtExamArrangement) {
        self.init(id: id, title: item.courseName, fields: [
            ("考试时间", item.examTime), ("考场", item.room), ("校区", item.campus),
            ("考试校区", item.examCampus), ("考试场次", item.sessionName), ("课程代码", item.courseCode),
            ("教师", item.teacher), ("座位号", item.seatNo), ("准考证号", item.ticketNo), ("备注", item.remark)
        ])
    }
}

struct ExamInfo: Equatable, Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

struct ExamOptions {
    let terms: [ExamChoice]
    let categories: [ExamChoice]

    init(terms: [ExamChoice], categories: [ExamChoice]) {
        self.terms = terms
        self.categories = categories
    }

    init(_ options: JwxtExamOptionsResult) {
        func choices(_ values: [JwxtOption]) -> [ExamChoice] {
            values.map { ExamChoice(id: $0.value, title: $0.label, selected: $0.selected) }
        }
        self.init(terms: choices(options.terms), categories: choices(options.categories))
    }
}

struct JwxtWebAttempt: Identifiable, Equatable {
    let id: UUID
    let generation: UUID
}

struct ExamAttempt {
    let authenticate: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<ExamOptions, PocketIssue>
    let loadOptions: @MainActor (ExamSection) async -> Result<ExamOptions, PocketIssue>
    let query: @MainActor (ExamSection, String, String) async -> Result<[ExamRow], PocketIssue>
    let makeupStatus: @MainActor () async -> Result<String, PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
    var callback: @MainActor (String, SchoolAccountAuthorizationToken) async -> Result<ExamOptions, PocketIssue> = { _, _ in
        .failure(.unexpected)
    }
    var canContinueOfficial: @MainActor () -> Bool = { false }
    var webURL: @MainActor () -> URL? = { nil }
    var allowsWeb: @MainActor (String) -> Bool = { _ in false }
    var isWebCallback: @MainActor (String) -> Bool = { _ in false }
    var academic: @MainActor (AcademicSection, String?, String?, Int32) async -> Result<JwxtAcademicPage, PocketIssue> = { _, _, _, _ in
        .failure(.unexpected)
    }
    var gradeDetail: @MainActor (JwxtAcademicRow) async -> Result<JwxtAcademicPage, PocketIssue> = { _ in
        .failure(.unexpected)
    }
    var classroomOptions: @MainActor (String?, String?, String?) async -> Result<JwxtClassroomOptions, PocketIssue> = { _, _, _ in
        .failure(.unexpected)
    }
    var classroomGrid: @MainActor (JwxtClassroomSelection) async -> Result<JwxtAcademicPage, PocketIssue> = { _ in
        .failure(.unexpected)
    }
}

@MainActor protocol ExamService {
    func begin() async -> Result<ExamAttempt, PocketIssue>
}

@MainActor struct ExamKitService: ExamService {
    func begin() async -> Result<ExamAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createJwxtExamsRepository()
        do {
            let login = try await repo.beginLogin()
            return .success(ExamAttempt(authenticate: { credential, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                return await read {
                    try await repo.completeSavedLogin(login: login, username: credential.username,
                                                      password: credential.password, authorization: gate)
                }.map(ExamOptions.init)
            }, loadOptions: { section in
                switch section {
                case .inClass:
                    return await read { try await repo.loadInClassOptions(login: login) }.map(ExamOptions.init)
                case .deferred:
                    return await read { try await repo.loadDeferredOptions(login: login) }.map(ExamOptions.init)
                case .arrangements, .level:
                    return .failure(.unexpected)
                }
            }, query: { section, term, category in
                switch section {
                case .arrangements:
                    return await read { try await repo.query(login: login, termId: term, categoryId: category) }.map { table in
                        table.items.enumerated().map { index, item in
                            ExamRow(id: index, arrangement: item)
                        }
                    }
                case .inClass:
                    return await read { try await repo.queryInClass(login: login, termId: term, categoryId: category) }.map { table in
                        table.items.enumerated().map { index, item in
                            ExamRow(id: index, title: item.courseName, fields: [
                                ("考试时间", item.examTime), ("教室", item.room), ("学年学期", item.term),
                                ("课程代码", item.courseCode), ("考试周次", item.examWeek), ("星期", item.weekday),
                                ("节次", item.section), ("监考／主考", item.invigilator), ("类型", item.examType), ("备注", item.remark)
                            ])
                        }
                    }
                case .level:
                    return await read { try await repo.queryLevel(login: login) }.map { table in
                        table.items.enumerated().map { index, item in
                            ExamRow(id: index, title: item.examCourse, fields: [
                                ("总成绩", item.totalScore), ("分数类成绩", item.numericScore), ("等级类成绩", item.gradeScore),
                                ("开始时间", item.startTime), ("结束时间", item.endTime), ("审核状态", item.auditStatus),
                                ("笔试", item.writtenScore), ("机试", item.machineScore), ("非百分制成绩", item.nonNumericScore)
                            ])
                        }
                    }
                case .deferred:
                    return await read { try await repo.queryDeferred(login: login, termId: term) }.map { table in
                        table.items.enumerated().map { index, item in
                            ExamRow(id: index, title: item.courseName, fields: [
                                ("审核状态", item.auditStatus), ("申请时间", item.applyTime), ("学年学期", item.term),
                                ("学时", item.hours), ("学分", item.credits), ("考试方式", item.examMethod),
                                ("成绩标识", item.scoreMark), ("缓考原因", item.reason)
                            ])
                        }
                    }
                }
            }, makeupStatus: {
                await read { try await repo.queryMakeupStatus(login: login) }.map { status in
                    status == .outsideRegistrationPeriod ? "当前不在补考报名时间" : "补考报名页可访问。如需办理，请使用教务官网。"
                }
            }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) }, callback: { raw, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                return await read {
                    try await repo.completeWebCallback(login: login, rawCallback: raw, authorization: gate)
                }.map(ExamOptions.init)
            }, canContinueOfficial: { login.canContinueOfficial() }, webURL: {
                URL(string: login.loginUrl)
            }, allowsWeb: { login.allowsWebNavigation(url: $0) }, isWebCallback: { login.isWebCallback(url: $0) }, academic: { section, term, secondary, page in
                await read { try await repo.queryAcademic(login: login, kind: section.kind, term: term, secondary: secondary, page: page) }
            }, gradeDetail: { row in
                await read { try await repo.queryGradeDetail(login: login, row: row) }
            }, classroomOptions: { campus, term, mode in
                await read { try await repo.loadClassroomOptions(login: login, campus: campus, term: term, periodMode: mode) }
            }, classroomGrid: { selection in
                await read { try await repo.queryClassroom(login: login, selection: selection) }
            }))
        } catch { return .failure(.unexpected) }
    }

    private func read<Value: AnyObject>(
        _ operation: () async throws -> PocketResult<Value>
    ) async -> Result<Value, PocketIssue> {
        do {
            let result = try await operation()
            guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
            return .success(value)
        } catch { return .failure(.unexpected) }
    }
}

@MainActor @Observable final class JwxtExamsModel {
    private struct SectionData {
        var options: ExamOptions?
        var rows: [ExamRow]?
        var term = ""
        var category = ""

        mutating func setOptions(_ options: ExamOptions) {
            self.options = options
            term = (options.terms.first { $0.selected } ?? options.terms.first)?.id ?? ""
            category = (options.categories.first { $0.selected } ?? options.categories.first)?.id ?? ""
        }
    }

    private let service: any ExamService
    @ObservationIgnored private var diagnostics: DiagnosticSettingsModel?
    private var generation = UUID()
    private var token: SchoolAccountAuthorizationToken?
    private var active: ExamAttempt?
    private(set) var web: JwxtWebAttempt?
    private var sections: [ExamSection: SectionData] = [:]
    private var makeupStatus: String?
    private var academicSections: [AcademicSection: AcademicSectionData] = [:]
    private(set) var area: JwxtArea = .exams
    private(set) var academicSection: AcademicSection = .grades
    private var academicDetail: AcademicDetail?
    private var classroomOptions: JwxtClassroomOptions?
    private var classroomGrid: JwxtAcademicPage?
    private(set) var section: ExamSection = .arrangements
    private(set) var busy = false
    private(set) var issue: PocketIssue?
    var isAuthorized: Bool { token?.isValid() == true && sections[.arrangements]?.options != nil }
    var visibleOptions: ExamOptions? { isAuthorized ? sections[section]?.options : nil }
    var visibleRows: [ExamRow]? { isAuthorized ? sections[section]?.rows : nil }
    var visibleMakeupStatus: String? { isAuthorized ? makeupStatus : nil }
    var term: String { sections[section]?.term ?? "" }
    var category: String { sections[section]?.category ?? "" }
    var canQuery: Bool {
        guard !busy, isAuthorized else { return false }
        if !section.usesTerm { return true }
        guard let options = visibleOptions, options.terms.contains(where: { $0.id == term }) else { return false }
        return !section.usesCategory || options.categories.contains { $0.id == category }
    }

    var visibleAcademic: AcademicSectionData? { isAuthorized ? academicSections[academicSection] : nil }
    var visibleGradeDetail: AcademicDetail? { isAuthorized ? academicDetail : nil }
    var visibleClassroomOptions: JwxtClassroomOptions? { isAuthorized ? classroomOptions : nil }
    var visibleClassroomGrid: JwxtAcademicPage? { isAuthorized ? classroomGrid : nil }

    init(service: (any ExamService)? = nil, diagnostics: DiagnosticSettingsModel? = nil) {
        self.service = service ?? ExamKitService()
        self.diagnostics = diagnostics
    }

    func sync(account: SchoolAccountModel, diagnostics: DiagnosticSettingsModel? = nil) async {
        guard !busy else { return }
        if let diagnostics { self.diagnostics = diagnostics }
        clear()
        guard account.hasSavedAccount, let t = account.authorizationToken(), t.isValid() else {
            issue = .authRequired
            self.diagnostics?.record(module: .jwxt, action: .authComplete, result: .fail, reason: .account)
            return
        }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let saved = try account.credentialForLogin(), account.revision == revision,
                  account.authorizationToken() === t, t.isValid() else { issue = .superseded; return }
            credential = saved
        } catch {
            issue = .storage
            self.diagnostics?.record(module: .jwxt, action: .authComplete, result: .fail, reason: .storage)
            return
        }
        token = t
        busy = true
        let current = generation
        let startedAt = Date()
        self.diagnostics?.record(module: .jwxt, action: .authStart, result: .ok)
        let result = await service.begin()
        guard current == generation, t.isValid() else {
            if case .success(let attempt) = result { attempt.cancel(); await attempt.end() }
            return
        }
        switch result {
        case .failure(let error):
            busy = false
            issue = error
            self.diagnostics?.record(
                module: .jwxt,
                action: .authComplete,
                result: diagnosticResult(for: error),
                reason: DiagnosticReason(issue: error),
                durationMs: elapsedMs(since: startedAt)
            )
        case .success(let attempt):
            active = attempt
            let outcome = await attempt.authenticate(credential, t)
            guard current == generation, t.isValid() else { return }
            busy = false
            let durationMs = elapsedMs(since: startedAt)
            switch outcome {
            case .failure(.authRequired) where attempt.canContinueOfficial() && attempt.webURL() != nil:
                web = JwxtWebAttempt(id: UUID(), generation: current)
                self.diagnostics?.record(
                    module: .jwxt,
                    action: .authComplete,
                    result: .blocked,
                    reason: .auth,
                    durationMs: durationMs
                )
            case .failure(let error):
                issue = error
                close()
                self.diagnostics?.record(
                    module: .jwxt,
                    action: .authComplete,
                    result: diagnosticResult(for: error),
                    reason: DiagnosticReason(issue: error),
                    durationMs: durationMs
                )
            case .success(let value):
                self.diagnostics?.record(
                    module: .jwxt,
                    action: .authComplete,
                    result: .ok,
                    durationMs: durationMs
                )
                sections[.arrangements, default: SectionData()].setOptions(value)
                await prepareArea()
            }
        }
    }

    func callback(_ raw: String, webAttempt: JwxtWebAttempt) async {
        guard web == webAttempt, webAttempt.generation == generation, !busy,
              let t = token, t.isValid(), let attempt = active else { return }
        web = nil
        busy = true
        issue = nil
        let current = generation
        let startedAt = Date()
        let outcome = await attempt.callback(raw, t)
        guard current == generation, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch outcome {
        case .success(let value):
            diagnostics?.record(
                module: .jwxt,
                action: .authComplete,
                result: .ok,
                durationMs: durationMs
            )
            sections[.arrangements, default: SectionData()].setOptions(value)
            await prepareArea()
        case .failure(let error):
            issue = error
            close()
            diagnostics?.record(
                module: .jwxt,
                action: .authComplete,
                result: diagnosticResult(for: error),
                reason: DiagnosticReason(issue: error),
                durationMs: durationMs
            )
        }
    }

    func cancelWebVerification() {
        if web != nil {
            diagnostics?.record(module: .jwxt, action: .authComplete, result: .cancelled, reason: .auth)
        }
        clear()
    }

    func webURL(for candidate: JwxtWebAttempt) -> URL? {
        guard web == candidate, candidate.generation == generation, token?.isValid() == true else { return nil }
        return active?.webURL()
    }

    func allowsWeb(_ url: String, attempt: JwxtWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, token?.isValid() == true else { return false }
        return active?.allowsWeb(url) == true
    }

    func isWebCallback(_ url: String, attempt: JwxtWebAttempt) -> Bool {
        guard web == attempt, attempt.generation == generation, token?.isValid() == true else { return false }
        return active?.isWebCallback(url) == true
    }

    func open(_ section: ExamSection) async {
        guard !busy, self.section != section else { return }
        self.section = section
        issue = nil
        await loadSelectedSection()
    }

    func loadSelectedSection() async {
        guard !busy, isAuthorized, let t = token, let attempt = active else { return }
        let selected = section
        switch selected {
        case .arrangements:
            return
        case .level:
            if visibleRows == nil { await query() }
        case .inClass, .deferred:
            guard visibleOptions == nil else { return }
            let current = generation
            let startedAt = Date()
            busy = true
            issue = nil
            let result = await attempt.loadOptions(selected)
            guard current == generation, t.isValid() else { return }
            busy = false
            let durationMs = elapsedMs(since: startedAt)
            switch result {
            case .success(let options):
                sections[selected, default: SectionData()].setOptions(options)
                diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: options.terms.count)
            case .failure(let error):
                diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
                handle(error)
            }
        }
    }

    func select(term: String, category: String) {
        guard !busy, let options = visibleOptions,
              options.terms.contains(where: { $0.id == term }),
              !section.usesCategory || options.categories.contains(where: { $0.id == category }) else { return }
        sections[section]?.term = term
        sections[section]?.category = category
        sections[section]?.rows = nil
        issue = nil
    }

    func query() async {
        guard canQuery, let t = token, let attempt = active else { return }
        let current = generation
        let selected = section
        let startedAt = Date()
        busy = true
        issue = nil
        sections[selected]?.rows = nil
        let result = await attempt.query(selected, term, category)
        guard current == generation, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let rows):
            sections[selected, default: SectionData()].rows = rows
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: rows.count)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            handle(error)
        }
    }

    func queryMakeupStatus() async {
        guard !busy, isAuthorized, section == .deferred, let t = token, let attempt = active else { return }
        let current = generation
        let startedAt = Date()
        busy = true
        issue = nil
        makeupStatus = nil
        let result = await attempt.makeupStatus()
        guard current == generation, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let status):
            makeupStatus = status
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            handle(error)
        }
    }

    func openArea(_ next: JwxtArea) async {
        guard !busy, next != area else { return }
        area = next
        if let first = next.sections.first { academicSection = first }
        issue = nil
        await prepareArea()
    }

    private func prepareArea() async {
        if area == .exams {
            await loadSelectedSection()
        } else if area == .classrooms {
            if visibleClassroomOptions == nil { await loadClassroom() }
        } else if visibleAcademic?.page == nil {
            await queryAcademic()
        }
    }

    func openAcademic(_ next: AcademicSection) async {
        guard !busy, next != academicSection, area.sections.contains(next) else { return }
        academicSection = next
        issue = nil
        if visibleAcademic?.page == nil { await queryAcademic() }
    }

    func selectAcademic(term: String? = nil, secondary: String? = nil) {
        guard !busy, let options = visibleAcademic?.page?.options else { return }
        if let term, options.terms.contains(where: { $0.value == term }) {
            academicSections[academicSection]?.term = term
        }
        if let secondary, options.secondary.contains(where: { $0.value == secondary }) {
            academicSections[academicSection]?.secondary = secondary
        }
    }

    func queryAcademic(page requestedPage: Int32? = nil) async {
        guard !busy, isAuthorized, area.sections.contains(academicSection), let t = token, let attempt = active else { return }
        let current = generation
        let selected = academicSection
        let filters = academicSections[selected]
        let startedAt = Date()
        busy = true
        issue = nil
        let page = requestedPage ?? max(1, filters?.page?.pageNumber ?? 1)
        let result = await attempt.academic(selected, filters?.term, filters?.secondary, page)
        guard current == generation, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let page):
            academicSections[selected, default: AcademicSectionData()].update(page)
            let count = page.groups.reduce(0) { $0 + $1.rows.count }
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: count)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            handle(error)
        }
    }

    func openGradeDetail(_ row: JwxtAcademicRow) async {
        guard !busy, isAuthorized, area == .grades, row.hasDetail, let t = token, let attempt = active else { return }
        let current = generation
        let detail = AcademicDetail(title: row.title)
        let startedAt = Date()
        academicDetail = detail
        busy = true
        let result = await attempt.gradeDetail(row)
        guard generation == current, t.isValid() else { return }
        busy = false
        guard academicDetail?.id == detail.id else { return }
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let page):
            academicDetail?.page = page
            let count = page.groups.reduce(0) { $0 + $1.rows.count }
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: count)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            if error == .authRequired || error == .superseded { handle(error) }
            else { academicDetail?.issue = error }
        }
    }

    func loadClassroom(campus: String? = nil, term: String? = nil, mode: String? = nil) async {
        guard !busy, isAuthorized, area == .classrooms, let t = token, let attempt = active else { return }
        let current = generation
        let startedAt = Date()
        busy = true
        issue = nil
        classroomGrid = nil
        let result = await attempt.classroomOptions(campus, term, mode)
        guard generation == current, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let options):
            classroomOptions = options
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: options.buildings.count)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            handle(error)
        }
    }

    func queryClassroom(_ selection: JwxtClassroomSelection) async {
        guard !busy, isAuthorized, area == .classrooms, let t = token, let attempt = active else { return }
        let current = generation
        let startedAt = Date()
        busy = true
        issue = nil
        classroomGrid = nil
        let result = await attempt.classroomGrid(selection)
        guard generation == current, t.isValid() else { return }
        busy = false
        let durationMs = elapsedMs(since: startedAt)
        switch result {
        case .success(let page):
            classroomGrid = page
            let count = page.groups.reduce(0) { $0 + $1.rows.count }
            diagnostics?.record(module: .jwxt, action: .queryComplete, result: .ok, durationMs: durationMs, itemCount: count)
        case .failure(let error):
            diagnostics?.record(module: .jwxt, action: .queryFail, result: diagnosticResult(for: error), reason: DiagnosticReason(issue: error), durationMs: durationMs)
            handle(error)
        }
    }

    func clearClassroomGrid() { classroomGrid = nil }

    func dismissGradeDetail() { academicDetail = nil }

    func clear() {
        generation = UUID()
        close()
        token = nil
        web = nil
        sections.removeAll()
        academicSections.removeAll()
        academicDetail = nil
        classroomOptions = nil
        classroomGrid = nil
        makeupStatus = nil
        busy = false
        issue = nil
    }

    private func handle(_ error: PocketIssue) {
        if error == .authRequired || error == .superseded { clear() }
        issue = error
    }

    private func diagnosticResult(for issue: PocketIssue) -> DiagnosticResult {
        switch issue {
        case .timeout: .timeout
        case .superseded: .cancelled
        default: .fail
        }
    }

    private func elapsedMs(since start: Date) -> Int {
        max(0, min(DiagnosticEvent.maxDurationMs, Int((Date().timeIntervalSince(start) * 1000).rounded())))
    }

    private func close() {
        guard let attempt = active else { return }
        active = nil
        attempt.cancel()
        Task { await attempt.end() }
    }
}
