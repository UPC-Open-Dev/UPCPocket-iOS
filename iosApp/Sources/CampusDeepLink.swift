import Foundation

enum CampusDeepLink: Equatable {
    enum TodoAction: Equatable {
        case list
        case create
        case item(UUID)
    }

    case timetable(day: String)
    case account
    case cardBalance
    case power
    case todo(TodoAction)

    static func parse(_ url: URL, now: Date = .now) -> CampusDeepLink? {
        guard url.scheme?.lowercased() == "upcpocket",
              let host = url.host?.lowercased() else {
            return nil
        }
        switch host {
        case "timetable":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let requestedDay = components?.queryItems?.first(where: { $0.name == "day" })?.value
            let day = (requestedDay.flatMap { CampusClock.date($0) != nil ? $0 : nil }) ?? CampusClock.day(now)
            return .timetable(day: day)
        case "account":
            return .account
        case "card":
            return .cardBalance
        case "power":
            return .power
        case "todo":
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = components?.queryItems ?? []
            if items.first(where: { $0.name == "action" })?.value?.lowercased() == "create" {
                return .todo(.create)
            }
            if let rawID = items.first(where: { $0.name == "id" })?.value,
               let id = UUID(uuidString: rawID) {
                return .todo(.item(id))
            }
            return .todo(.list)
        default:
            return nil
        }
    }
}

/// Only the latest widget link can wait for startup data in a window.
enum PendingWidgetLink {
    case none
    case todo(CampusDeepLink.TodoAction)
    case imported(String)
    case account(String)
    case campus(day: String, authorization: SchoolAccountAuthorizationToken, session: UUID)

    mutating func receive(_ link: CampusDeepLink, plannerReady: Bool) -> CampusDeepLink? {
        if case .todo(let action) = link, !plannerReady {
            self = .todo(action)
            return nil
        }
        self = .none
        return link
    }

    mutating func takeTodo() -> CampusDeepLink? {
        guard case .todo(let action) = self else { return nil }
        self = .none
        return .todo(action)
    }

    mutating func clearWeek() {
        if case .todo = self { return }
        self = .none
    }

    mutating func takeAccountDay(viewingCampus: Bool, focusedDay: String?) -> String? {
        guard case .account(let day) = self else { return nil }
        self = .none
        return viewingCampus && focusedDay == day ? day : nil
    }

    mutating func takeCampusDay(viewingCampus: Bool, focusedDay: String?, session: UUID) -> String? {
        guard case .campus(let day, let authorization, let expected) = self else { return nil }
        self = .none
        guard viewingCampus, focusedDay == day, authorization.isValid(), expected == session else { return nil }
        return day
    }
}
