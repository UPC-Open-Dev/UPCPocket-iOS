import Foundation
import UPCPocketKit

struct CampusFix: Equatable, Sendable {
    static let maxDisplayAgeMillis: Int64 = 15_000
    static let maxNavigableAgeMillis: Int64 = 15_000
    static let maxNavigableAccuracyMeters: Double = 30.0

    let lon: Double
    let lat: Double
    let accuracy: Double
    let uptimeMillis: Int64
    let precise: Bool
    let bearing: Double?

    var point: MapPoint { MapPoint(lon: lon, lat: lat) }

    init(lon: Double, lat: Double, accuracy: Double, uptimeMillis: Int64, precise: Bool, bearing: Double?) {
        self.lon = lon
        self.lat = lat
        self.accuracy = accuracy
        self.uptimeMillis = uptimeMillis
        self.precise = precise
        self.bearing = bearing
    }

    init(point: MapPoint, accuracy: Double, uptimeMillis: Int64, precise: Bool, bearing: Double?) {
        self.init(lon: point.lon, lat: point.lat, accuracy: accuracy, uptimeMillis: uptimeMillis, precise: precise, bearing: bearing)
    }

    func canNavigate(nowMillis: Int64) -> Bool {
        let age = nowMillis - uptimeMillis
        return precise
            && accuracy > 0
            && accuracy <= Self.maxNavigableAccuracyMeters
            && age >= 0
            && age <= Self.maxNavigableAgeMillis
    }
}


@MainActor
final class CampusLocationFeed {
    var usablePreviewPoint: MapPoint? { nil }
    var statusMessage: String? { PocketIssue.closedSource.detail }

    func requestSingleFix() {}
    func startContinuous() {}
    func stop(preserveMessage: Bool = false) {}
}
