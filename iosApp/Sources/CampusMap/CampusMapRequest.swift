import Foundation

enum CampusMapRequest: Hashable, Sendable {
    case exact(campus: CampusChoice, placeId: String, label: String)
    case timetableText(String)

    var displayLabel: String {
        switch self {
        case .exact(_, _, let label): label
        case .timetableText(let raw): raw
        }
    }
}
