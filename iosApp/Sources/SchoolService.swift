import Foundation
import UPCPocketKit

struct SchoolLogin: Identifiable {
    let id = UUID()
    let url: URL
    let allowsNavigation: @MainActor (String) -> Bool
    let isLandingPage: @MainActor (String) -> Bool
    let complete: @MainActor (String, [HTTPCookie]) async -> Result<SchoolIndex, PocketIssue>
    let cancel: @MainActor () async -> Void
    var completeSaved: (@MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<SchoolIndex, PocketIssue>)? = nil
    var completeAuthorized: (@MainActor (String, [HTTPCookie], SchoolAccountAuthorizationToken) async -> Result<SchoolIndex, PocketIssue>)? = nil
}

@MainActor
protocol TimetableService {
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue>
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue>
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue>
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue>
    func beginLogin() async -> Result<SchoolLogin, PocketIssue>
    func signOut() async -> Result<Void, PocketIssue>
    func time(for period: Int) -> BellTime?
}

@MainActor
protocol ClassroomService {
    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue>
}

@MainActor
struct SchoolKitService: TimetableService, ClassroomService {
    private var timetable: TimetableRepository { UpcPocket.shared.timetable }

    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> {
        await read({ try await timetable.cachedIndex() }, map: makeIndex)
    }

    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        await read({
            try await timetable.cachedWeek(
                year: selection.term.year, term: selection.term.term, week: Int32(selection.number)
            )
        }, map: { Self.makeWeek($0) })
    }

    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        await read({ try await timetable.cachedWeekForDate(date: day) }, map: { Self.makeWeek($0) })
    }

    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        await read({
            try await timetable.syncWeek(
                year: selection.term.year, term: selection.term.term, week: Int32(selection.number)
            )
        }, map: { Self.makeWeek($0) })
    }

    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        do {
            let attempt = try await timetable.beginLogin()
            guard let url = URL(string: attempt.loginUrl), attempt.allowsNavigation(url: url.absoluteString) else {
                try? await timetable.cancelLogin(login: attempt)
                return .failure(.invalidResponse)
            }
            return .success(SchoolLogin(
                url: url,
                allowsNavigation: { attempt.allowsNavigation(url: $0) },
                isLandingPage: { attempt.isLandingPage(url: $0) },
                complete: { landing, cookies in
                    let scoped = cookies.compactMap(Self.businessCookie)
                    return await read({
                        try await timetable.completeLogin(login: attempt, landingUrl: landing, cookies: scoped)
                    }, map: makeIndex)
                },
                cancel: { _ = try? await timetable.cancelLogin(login: attempt) },
                completeSaved: { credential, token in
                    guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                    return await read({
                        try await timetable.completeSavedLogin(
                            login: attempt, username: credential.username, password: credential.password,
                            authorization: gate
                        )
                    }, map: makeIndex)
                },
                completeAuthorized: { landing, cookies, token in
                    guard let gate = token.timetableAuthorization() else { return .failure(.superseded) }
                    let scoped = cookies.compactMap(Self.businessCookie)
                    return await read({
                        try await timetable.completeAuthorizedLogin(
                            login: attempt, landingUrl: landing, cookies: scoped,
                            authorization: gate
                        )
                    }, map: makeIndex)
                }
            ))
        } catch {
            return .failure(.unexpected)
        }
    }

    func signOut() async -> Result<Void, PocketIssue> {
        do {
            if let error = try await timetable.signOut() {
                return .failure(PocketIssue(sharedCode: error.name))
            }
            return .success(())
        } catch {
            return .failure(.unexpected)
        }
    }

    func time(for period: Int) -> BellTime? {
        guard WeekLayout.periods.contains(period),
              let slot = TimetableBellSchedule.shared.timeForPeriod(period: Int32(period)) else { return nil }
        return BellTime(startsAt: slot.startsAt, endsAt: slot.endsAt)
    }

    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        let query = FreeClassroomQuery(
            campus: filters.campus == .tangdaowan ? .tangdaowan : .guzhenkou,
            date: filters.day,
            building: filters.building,
            periods: filters.periods.sorted().map { KotlinInt(int: Int32($0)) }
        )
        return await read({ try await UpcPocket.shared.classrooms.query(query: query) }) { result in
            ClassroomAvailability(
                buildings: result.buildings,
                rooms: result.rooms.map {
                    AvailableClassroom(
                        id: $0.code,
                        name: $0.name,
                        building: $0.building,
                        capacity: $0.capacity.map { Int($0.intValue) },
                        available: $0.available,
                        campus: filters.campus.schoolLabel
                    )
                },
                fetchedAt: Date(timeIntervalSince1970: Double(result.fetchedAtEpochMillis) / 1000),
                query: filters
            )
        }
    }

    private func read<Value: AnyObject, Output>(
        _ request: () async throws -> PocketResult<Value>, map: (Value) -> Output
    ) async -> Result<Output, PocketIssue> {
        do {
            let result = try await request()
            if let value = result.value { return .success(map(value)) }
            return .failure(PocketIssue(sharedCode: result.error?.name))
        } catch {
            return .failure(.unexpected)
        }
    }

    private func makeIndex(_ index: TimetableIndex) -> SchoolIndex {
        SchoolIndex(
            terms: index.terms.map { SchoolTerm(
                id: termID($0), label: $0.label, startDate: $0.startDate, totalWeeks: Int($0.totalWeeks)
            ) },
            currentTerm: index.currentTerm.map(termID),
            reportedWeek: index.currentWeek.map { Int($0.intValue) }
        )
    }

    static func makeWeek(_ week: TimetableWeek, isImported: Bool = false) -> SchoolWeek {
        SchoolWeek(
            selection: WeekSelection(term: TermID(year: week.term.year, term: week.term.term), number: Int(week.week)),
            days: week.dates,
            courses: week.meetings.map { CourseMeeting(
                id: $0.id, name: $0.name, day: $0.date, firstPeriod: Int($0.startPeriod), lastPeriod: Int($0.endPeriod),
                location: $0.location, teacher: $0.teacher, weeks: $0.weekLabel,
                importedTime: $0.importedClock.flatMap { clock in
                    let parts = clock.split(separator: "–")
                    return parts.count == 2 ? BellTime(startsAt: String(parts[0]), endsAt: String(parts[1])) : nil
                }
            ) },
            fetchedAt: Date(timeIntervalSince1970: Double(week.fetchedAtEpochMillis) / 1000),
            isImported: isImported
        )
    }

    private func termID(_ term: TimetableTerm) -> TermID {
        TermID(year: term.year, term: term.term)
    }

    static func isBusinessCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return domain.lowercased() == "app.upc.edu.cn"
    }

    private static func businessCookie(_ cookie: HTTPCookie) -> TimetableWebCookie? {
        guard isBusinessCookie(cookie) else { return nil }
        return TimetableWebCookie(
            name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path,
            expiresAtEpochMillis: cookie.expiresDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? Int64.max
        )
    }
}
