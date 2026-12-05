import Foundation
import Observation
import UPCPocketKit

struct ExamChoice: Equatable, Identifiable {
    let id: String
    let title: String
    var selected = false
}
struct ExamRow: Equatable, Identifiable {
    let id: String
    let title: String
    let time: String
    let location: String
    var details: [ExamInfo] = []

    static func make(id: String, title: String, time: String, location: String,
                     campus: String, examCampus: String, session: String, courseCode: String,
                     teacher: String, seat: String, ticket: String, remark: String) -> ExamRow {
        let fields = [("校区", campus), ("考试校区", examCampus), ("考试场次", session),
                      ("课程代码", courseCode), ("教师", teacher), ("座位号", seat),
                      ("准考证号", ticket), ("备注", remark)]
        return ExamRow(id: id, title: title, time: time, location: location,
                       details: fields.compactMap { label, value in
                           let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                           return clean.isEmpty ? nil : ExamInfo(label: label, value: clean)
                       })
    }
}
struct ExamInfo: Equatable, Identifiable { let label: String; let value: String; var id: String { label } }
struct ExamOptions {
    let terms: [ExamChoice]
    let categories: [ExamChoice]
}
struct ExamAttempt {
    let authenticate: @MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<ExamOptions, PocketIssue>
    let query: @MainActor (String, String) async -> Result<[ExamRow], PocketIssue>
    let cancel: @MainActor () -> Void
    let end: @MainActor () async -> Void
}
@MainActor protocol ExamService { func begin() async -> Result<ExamAttempt, PocketIssue> }

@MainActor struct ExamKitService: ExamService {
    func begin() async -> Result<ExamAttempt, PocketIssue> {
        let repo = UpcPocket.shared.createJwxtExamsRepository()
        do {
            let login = try await repo.beginLogin()
            return .success(ExamAttempt(authenticate: { credential, token in
                guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                do {
                    let result = try await repo.completeSavedLogin(login: login, username: credential.username, password: credential.password, authorization: gate)
                    guard let options = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    return .success(ExamOptions(terms: options.terms.map { ExamChoice(id: $0.value, title: $0.label, selected: $0.selected) }, categories: options.categories.map { ExamChoice(id: $0.value, title: $0.label, selected: $0.selected) }))
                } catch { return .failure(.unexpected) }
            }, query: { term, category in
                do {
                    let result = try await repo.query(login: login, termId: term, categoryId: category)
                    guard let data = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
                    guard data.status.name == "SUCCESS" || data.status.name == "EMPTY" else {
                        return .failure(data.status.name == "AUTH_REQUIRED" ? .authRequired : .invalidResponse)
                    }
                    return .success(data.items.enumerated().map { i, item in
                        ExamRow.make(id: "\(i)", title: item.courseName, time: item.examTime, location: item.room,
                                     campus: item.campus, examCampus: item.examCampus, session: item.sessionName,
                                     courseCode: item.courseCode, teacher: item.teacher, seat: item.seatNo,
                                     ticket: item.ticketNo, remark: item.remark)
                    })
                } catch { return .failure(.unexpected) }
            }, cancel: { login.cancelRequests() }, end: { try? await repo.end(login: login) }))
        } catch { return .failure(.unexpected) }
    }
}

@MainActor @Observable final class JwxtExamsModel {
    private let service: any ExamService
    private var generation = UUID()
    private var readID = UUID()
    private var token: SchoolAccountAuthorizationToken?
    private var active: ExamAttempt?
    private(set) var options: ExamOptions?
    private(set) var rows: [ExamRow]?
    private(set) var term = ""
    private(set) var category = ""
    private(set) var busy = false
    private(set) var issue: PocketIssue?
    var visibleOptions: ExamOptions? { token?.isValid() == true ? options : nil }
    var visibleRows: [ExamRow]? { token?.isValid() == true ? rows : nil }
    init(service: (any ExamService)? = nil) { self.service = service ?? ExamKitService() }

    func sync(account: SchoolAccountModel) async {
        guard !busy else { return }
        clear()
        guard account.hasSavedAccount, let t = account.authorizationToken(), t.isValid() else { issue = .authRequired; return }
        let revision = account.revision
        let credential: SchoolAccountCredential
        do {
            guard let saved = try account.credentialForLogin(), account.revision == revision,
                  account.authorizationToken() === t, t.isValid() else { issue = .superseded; return }
            credential = saved
        } catch { issue = .storage; return }
        token = t; busy = true
        let current = generation
        let result = await service.begin()
        guard current == generation, t.isValid() else {
            if case .success(let attempt) = result { attempt.cancel(); await attempt.end() }
            return
        }
        switch result {
        case .failure(let error): busy = false; issue = error
        case .success(let attempt):
            active = attempt
            let outcome = await attempt.authenticate(credential, t)
            guard current == generation, t.isValid() else { return }
            busy = false
            switch outcome {
            case .failure(let error): issue = error; close()
            case .success(let value):
                options = value
                term = (value.terms.first { $0.selected } ?? value.terms.first)?.id ?? ""
                category = (value.categories.first { $0.selected } ?? value.categories.first)?.id ?? ""
            }
        }
    }
    func select(term: String, category: String) {
        guard !busy, visibleOptions?.terms.contains(where: { $0.id == term }) == true,
              visibleOptions?.categories.contains(where: { $0.id == category }) == true else { return }
        self.term = term; self.category = category; rows = nil; issue = nil; readID = UUID()
    }
    func query() async {
        guard !busy, let t = token, t.isValid(), let attempt = active, !term.isEmpty, !category.isEmpty else { return }
        let current = generation, read = UUID(); readID = read; busy = true; issue = nil; rows = nil
        let result = await attempt.query(term, category)
        guard generation == current, readID == read, t.isValid() else { return }
        busy = false
        switch result {
        case .success(let value): rows = value
        case .failure(let error):
            issue = error
            if error == .authRequired || error == .superseded { options = nil; rows = nil; close() }
        }
    }
    func clear() {
        generation = UUID(); readID = UUID(); close(); token = nil; options = nil; rows = nil
        term = ""; category = ""; busy = false; issue = nil
    }
    private func close() { if let attempt = active { active = nil; attempt.cancel(); Task { await attempt.end() } } }
}
