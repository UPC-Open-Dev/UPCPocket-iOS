import UPCPocketKit

enum CampusTurnKind: Equatable, Sendable {
    case straight
    case slightLeft
    case slightRight
    case left
    case right
    case uTurn
    case walkHandoff
    case arrive

    var systemImage: String {
        switch self {
        case .straight: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .slightRight: "arrow.up.right"
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .uTurn: "arrow.uturn.down"
        case .walkHandoff: "figure.walk"
        case .arrive: "flag.checkered"
        }
    }
}

struct CampusGuidance: Equatable, Sendable {
    let instruction: String
    let turnKind: CampusTurnKind
    let metersToInstruction: Double
    let remainingMeters: Double
    let remainingSeconds: Int

    var headlineText: String {
        if metersToInstruction >= 10 && turnKind != .straight {
            return "\(Int(metersToInstruction.rounded())) 米后\(instruction)"
        }
        return instruction
    }

    var remainingDistanceText: String {
        let rounded = Int(remainingMeters.rounded())
        return rounded < 10 ? "不到 10 米" : "剩余 \(rounded) 米"
    }

    var remainingDurationText: String {
        let minutes = max(1, Int(ceil(Double(remainingSeconds) / 60.0)))
        return "约 \(minutes) 分钟"
    }
}

struct CampusRouteMatch: Equatable, Sendable {
    let alongMeters: Double
    let offRoadMeters: Double
}

struct CampusRoutePosition: Equatable, Sendable {
    let segmentIndex: Int
    let fraction: Double
    let lon: Double
    let lat: Double

    var point: MapPoint { MapPoint(lon: lon, lat: lat) }

    init(segmentIndex: Int, fraction: Double, lon: Double, lat: Double) {
        self.segmentIndex = segmentIndex
        self.fraction = fraction
        self.lon = lon
        self.lat = lat
    }

    init(segmentIndex: Int, fraction: Double, point: MapPoint) {
        self.init(segmentIndex: segmentIndex, fraction: fraction, lon: point.lon, lat: point.lat)
    }
}


struct CampusRouteTracker {
    init(route: MapRoute) {}

    func match(_ point: MapPoint) -> CampusRouteMatch? { nil }
}
