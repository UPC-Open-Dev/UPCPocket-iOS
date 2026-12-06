import Foundation
import UPCPocketKit

enum CampusGeoMath {
    static func distanceMeters(_ a: MapPoint, _ b: MapPoint) -> Double {
        let scale = cos((a.lat + b.lat) * .pi / 360.0)
        let dx = (b.lon - a.lon) * scale
        let dy = b.lat - a.lat
        return hypot(dx, dy) * 111_195.0
    }

    static func bearingDegrees(from a: MapPoint, to b: MapPoint) -> Double {
        let scale = cos((a.lat + b.lat) * .pi / 360.0)
        let east = (b.lon - a.lon) * scale
        let north = b.lat - a.lat
        let degrees = atan2(east, north) * 180.0 / .pi
        return normalizedAngle(degrees)
    }

    static func normalizedAngle(_ degrees: Double) -> Double {
        let mod = degrees.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    static func signedDelta(_ fromDegrees: Double, _ toDegrees: Double) -> Double {
        let raw = normalizedAngle(toDegrees - fromDegrees + 180.0) - 180.0
        return raw == 180.0 ? -180.0 : raw
    }

    static func project(
        _ point: MapPoint,
        onto a: MapPoint,
        _ b: MapPoint
    ) -> (point: MapPoint, fraction: Double, distance: Double) {
        let scale = cos((a.lat + b.lat) * .pi / 360.0)
        let dx = (b.lon - a.lon) * scale
        let dy = b.lat - a.lat
        let len = dx * dx + dy * dy
        let rawT: Double
        if len == 0 {
            rawT = 0
        } else {
            rawT = ((point.lon - a.lon) * scale * dx + (point.lat - a.lat) * dy) / len
        }
        let t = min(1.0, max(0.0, rawT))
        let projected = MapPoint(lon: a.lon + (b.lon - a.lon) * t, lat: a.lat + (b.lat - a.lat) * t)
        return (projected, t, distanceMeters(point, projected))
    }
}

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
    let point: MapPoint
}

struct CampusRouteTracker {
    private static let walkMetersPerSecond = 1.35
    private static let bikeMetersPerSecond = 3.6

    private struct RouteCue {
        let at: Double
        let instruction: String
        let turnKind: CampusTurnKind
        let gentle: Bool
        let handoff: Bool
    }

    let points: [MapPoint]
    let distances: [Double]
    let bearings: [Double]
    let totalMeters: Double
    let bikeRequested: Bool
    let walkFromIndex: Int?
    let walkFromMeters: Double?
    let cyclingMeters: Double
    let walkingMeters: Double
    let destinationEntranceId: String?
    let destinationEntranceName: String?
    let startFromEntrance: Bool
    let arrivalNotice: String
    private let cues: [RouteCue]

    init(route: MapRoute, bikeRequested: Bool, destinationName: String? = nil) {
        let pts = route.points
        self.points = pts
        var cum = Array(repeating: 0.0, count: pts.count)
        var segBearings: [Double] = []
        if pts.count >= 2 {
            segBearings.reserveCapacity(pts.count - 1)
            for idx in 1..<pts.count {
                cum[idx] = cum[idx - 1] + CampusGeoMath.distanceMeters(pts[idx - 1], pts[idx])
                segBearings.append(CampusGeoMath.bearingDegrees(from: pts[idx - 1], to: pts[idx]))
            }
        }
        self.distances = cum
        self.bearings = segBearings
        self.totalMeters = cum.last ?? route.meters
        self.bikeRequested = bikeRequested
        let walkIdx: Int? = (route.walkFromIndex >= 0 && Int(route.walkFromIndex) < pts.count)
            ? Int(route.walkFromIndex)
            : nil
        self.walkFromIndex = walkIdx
        self.walkFromMeters = walkIdx.map { cum[$0] }
        let cyc = bikeRequested ? (walkIdx.map { cum[$0] } ?? (cum.last ?? route.meters)) : 0.0
        self.cyclingMeters = cyc
        self.walkingMeters = max(0.0, (cum.last ?? route.meters) - cyc)
        self.destinationEntranceId = route.destinationEntranceId
        self.destinationEntranceName = route.destinationEntrance
        self.startFromEntrance = route.startFromEntrance
        if route.destinationEntrance == nil && destinationName == nil {
            self.arrivalNotice = "已到达目的地附近"
        } else {
            self.arrivalNotice = "已到达\(route.destinationEntrance ?? destinationName ?? "目的地")"
        }

        var builtCues: [RouteCue] = []
        if pts.count >= 3 {
            for idx in 1..<(pts.count - 1) {
                if idx == walkIdx {
                    builtCues.append(
                        RouteCue(at: cum[idx], instruction: "请下车步行", turnKind: .walkHandoff, gentle: false, handoff: true)
                    )
                    continue
                }
                let first = walkIdx.map { idx > $0 ? $0 : 0 } ?? 0
                let last = walkIdx.map { idx < $0 ? $0 : (pts.count - 1) } ?? (pts.count - 1)
                var before = idx - 1
                while before > first && cum[idx] - cum[before] < 8.0 { before -= 1 }
                var after = idx + 1
                while after < last && cum[after] - cum[idx] < 8.0 { after += 1 }
                let inBearing = CampusGeoMath.bearingDegrees(from: pts[before], to: pts[idx])
                let outBearing = CampusGeoMath.bearingDegrees(from: pts[idx], to: pts[after])
                let angle = CampusGeoMath.signedDelta(inBearing, outBearing)
                if abs(angle) < 25.0 { continue }
                let gentle = abs(angle) < 35.0
                if let prev = builtCues.last, !prev.handoff, cum[idx] - prev.at < 16.0 {
                    if !prev.gentle || gentle { continue }
                    builtCues.removeLast()
                }
                let (instruction, turnKind): (String, CampusTurnKind) = if abs(angle) >= 155.0 {
                    ("掉头", .uTurn)
                } else if gentle && angle < 0 {
                    ("向左前方行进", .slightLeft)
                } else if gentle {
                    ("向右前方行进", .slightRight)
                } else if angle < 0 {
                    ("向左转", .left)
                } else {
                    ("向右转", .right)
                }
                builtCues.append(RouteCue(at: cum[idx], instruction: instruction, turnKind: turnKind, gentle: gentle, handoff: false))
            }
        }
        let endLabel = route.destinationEntrance.map { "到达\($0)" } ?? "到达目的地"
        builtCues.append(RouteCue(at: cum.last ?? route.meters, instruction: endLabel, turnKind: .arrive, gentle: false, handoff: false))
        self.cues = builtCues
    }

    func modeIsBike(at alongMeters: Double) -> Bool {
        if let walkFromMeters, alongMeters >= walkFromMeters { return false }
        return bikeRequested
    }

    func match(
        point: MapPoint,
        previousMeters: Double,
        accuracy: Double,
        elapsedSeconds: Double = 1.0,
        bearing: Double? = nil
    ) -> CampusRouteMatch? {
        guard points.count >= 2 else { return nil }
        let behind = max(18.0, accuracy)
        let speed = modeIsBike(at: previousMeters) ? Self.bikeMetersPerSecond : Self.walkMetersPerSecond
        let plausibleTravel = min(12.0, max(0.0, elapsedSeconds)) * speed * 1.6
        let ahead = plausibleTravel + max(18.0, accuracy * 1.25)
        let offRouteThreshold = max(22.0, accuracy * 1.5)
        let movingBearing = bearing.flatMap { $0.isFinite ? CampusGeoMath.normalizedAngle($0) : nil }

        var closest: CampusRouteMatch?
        var lowestScore = Double.infinity
        for idx in 0..<(points.count - 1) {
            if distances[idx + 1] < previousMeters - behind || distances[idx] > previousMeters + ahead {
                continue
            }
            let projection = CampusGeoMath.project(point, onto: points[idx], points[idx + 1])
            if projection.distance > offRouteThreshold { continue }
            let along = distances[idx] + projection.fraction * (distances[idx + 1] - distances[idx])
            if along < previousMeters - behind || along > previousMeters + ahead { continue }

            let progressPenalty = max(0.0, along - previousMeters - plausibleTravel - 8.0) * 0.25
            let directionPenalty: Double
            if let heading = movingBearing {
                let diff = abs(CampusGeoMath.signedDelta(bearings[idx], heading))
                directionPenalty = min(90.0, diff) / 90.0 * 2.0
            } else {
                directionPenalty = 0.0
            }
            let score = projection.distance + progressPenalty + directionPenalty
            if score < lowestScore {
                lowestScore = score
                closest = CampusRouteMatch(alongMeters: along, offRoadMeters: projection.distance)
            }
        }
        return closest
    }

    func positionAt(alongMeters: Double) -> CampusRoutePosition? {
        guard points.count >= 2, alongMeters.isFinite, let total = distances.last else { return nil }
        let along = min(total, max(0.0, alongMeters))
        var seg = 0
        for idx in 0..<(points.count - 1) {
            seg = idx
            if distances[idx + 1] >= along { break }
        }
        let segLen = distances[seg + 1] - distances[seg]
        let frac = segLen > 0 ? min(1.0, max(0.0, (along - distances[seg]) / segLen)) : 1.0
        let a = points[seg]
        let b = points[seg + 1]
        let pt = MapPoint(lon: a.lon + (b.lon - a.lon) * frac, lat: a.lat + (b.lat - a.lat) * frac)
        return CampusRoutePosition(segmentIndex: seg, fraction: frac, point: pt)
    }

    func guidance(along: Double) -> CampusGuidance {
        let progress = min(totalMeters, max(0.0, along))
        let remaining = max(0.0, totalMeters - progress)
        let cyclingRemaining = max(0.0, cyclingMeters - progress)
        let cue = cues.first { candidate in
            candidate.at >= (candidate.handoff ? progress : progress - 3.0)
        } ?? cues.last!
        let gap = max(0.0, cue.at - progress)
        let seconds = Int(ceil(
            cyclingRemaining / Self.bikeMetersPerSecond +
                (remaining - cyclingRemaining) / Self.walkMetersPerSecond
        ))
        if gap > 120.0 {
            return CampusGuidance(
                instruction: "沿当前道路直行",
                turnKind: .straight,
                metersToInstruction: 0,
                remainingMeters: remaining,
                remainingSeconds: seconds
            )
        }
        return CampusGuidance(
            instruction: cue.instruction,
            turnKind: cue.turnKind,
            metersToInstruction: gap,
            remainingMeters: remaining,
            remainingSeconds: seconds
        )
    }
}
