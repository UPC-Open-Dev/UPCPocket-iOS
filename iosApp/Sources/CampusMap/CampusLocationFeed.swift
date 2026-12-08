import Foundation
import UPCPocketKit

struct CampusFix: Equatable, Sendable {
    static let maxDisplayAgeMillis: Int64 = 15_000
    static let maxNavigableAgeMillis: Int64 = 15_000
    static let maxNavigableAccuracyMeters: Double = 30.0

    let point: MapPoint
    let accuracy: Double
    let uptimeMillis: Int64
    let precise: Bool
    let bearing: Double?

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
