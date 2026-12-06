import Foundation

enum CampusDeepLink: Equatable {
    case timetable(day: String)
    case account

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
        default:
            return nil
        }
    }
}
