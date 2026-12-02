import Foundation
import UPCPocketKit

struct SchoolLogin: Identifiable {
    let id = UUID()
    let url: URL
    let allowsNavigation: @MainActor (String) -> Bool
    let isLandingPage: @MainActor (String) -> Bool
    let complete: @MainActor (String, [HTTPCookie]) async -> Result<SchoolIndex, PocketIssue>
    let cancel: @MainActor () async -> Void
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
    let access: CampusAccess = .build

    private static let repositories = CampusRepositories(
        timetableEnabled: CampusAccess.build.timetable,
        classroomsEnabled: CampusAccess.build.classrooms
    )
    static var campusRequestCount: Int { Int(repositories.requestCount) }

    private var timetable: TimetableRepository { Self.repositories.timetable }

    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await read({ try await timetable.cachedIndex() }, map: makeIndex)
    }

    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await read({
            try await timetable.cachedWeek(
                year: selection.term.year, term: selection.term.term, week: Int32(selection.number)
            )
        }, map: makeWeek)
    }

    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await read({ try await timetable.cachedWeekForDate(date: day) }, map: makeWeek)
    }

    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
        return await read({
            try await timetable.syncWeek(
                year: selection.term.year, term: selection.term.term, week: Int32(selection.number)
            )
        }, map: makeWeek)
    }

    func beginLogin() async -> Result<SchoolLogin, PocketIssue> {
        guard access.timetable else { return .failure(.campusAccessDisabled) }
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
                cancel: { _ = try? await timetable.cancelLogin(login: attempt) }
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
        guard (1...14).contains(period),
              let slot = TimetableBellSchedule.shared.timeForPeriod(period: Int32(period)) else { return nil }
        return BellTime(startsAt: slot.startsAt, endsAt: slot.endsAt)
    }

    func query(_ filters: ClassroomFilters) async -> Result<ClassroomAvailability, PocketIssue> {
        guard access.classrooms else { return .failure(.campusAccessDisabled) }
        let query = FreeClassroomQuery(
            campus: filters.campus == .tangdaowan ? .tangdaowan : .guzhenkou,
            date: filters.day,
            building: filters.building,
            periods: filters.periods.sorted().map { KotlinInt(int: Int32($0)) }
        )
        return await read({ try await Self.repositories.classrooms.query(query: query) }) { result in
            ClassroomAvailability(buildings: result.buildings, rooms: result.availableRooms.map {
                AvailableClassroom(id: $0.code, name: $0.name, building: $0.building, capacity: $0.capacity.map { Int($0.intValue) })
            })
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

    private func makeWeek(_ week: TimetableWeek) -> SchoolWeek {
        SchoolWeek(
            selection: WeekSelection(term: termID(week.term), number: Int(week.week)),
            days: week.dates,
            courses: week.meetings.map { CourseMeeting(
                id: $0.id, name: $0.name, day: $0.date, firstPeriod: Int($0.startPeriod), lastPeriod: Int($0.endPeriod),
                location: $0.location, teacher: $0.teacher, weeks: $0.weekLabel
            ) },
            fetchedAt: Date(timeIntervalSince1970: Double(week.fetchedAtEpochMillis) / 1000)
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
