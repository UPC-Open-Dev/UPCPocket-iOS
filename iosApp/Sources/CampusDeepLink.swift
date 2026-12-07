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
