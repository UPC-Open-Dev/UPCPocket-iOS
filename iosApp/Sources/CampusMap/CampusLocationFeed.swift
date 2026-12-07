import CoreLocation
import Foundation
import Observation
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

enum CampusLocationStatus: Equatable, Sendable {
    case off
    case waiting
    case noFix
    case accurate
    case lowAccuracy
    case approximate
    case denied
    case unavailable

    var message: String {
        switch self {
        case .off: ""
        case .waiting: "正在获取当前位置…"
        case .noFix: "暂未获取到定位信号，请在室外开阔处重试。"
        case .accurate: "已获取精确定位"
        case .lowAccuracy: "当前定位精度较低，建议移至室外。"
        case .approximate: "当前为粗略定位，请在系统设置中开启“精确位置”。"
        case .denied: "定位未授权，请在系统设置中允许使用位置。"
        case .unavailable: "当前设备不支持定位服务。"
        }
    }
}

struct CampusFixSelection: Sendable {
    static let displayAgeMillis: Int64 = 15_000
    static let accuracyHoldMillis: Int64 = 4_000
    static let accuracyDropMeters: Double = 8.0

    private var newest: CampusFix?
    private var displayed: CampusFix?

    mutating func offer(_ fix: CampusFix) {
        if let previous = newest {
            let newerTime = fix.uptimeMillis > previous.uptimeMillis
            let sameTimeMoreAccurate = fix.uptimeMillis == previous.uptimeMillis && fix.accuracy < previous.accuracy
            guard newerTime || sameTimeMoreAccurate else { return }
        }
        newest = fix
    }

    mutating func current(nowMillis: Int64) -> CampusFix? {
        let candidate = newest.flatMap { fix -> CampusFix? in
            let age = nowMillis - fix.uptimeMillis
            return (0...Self.displayAgeMillis).contains(age) ? fix : nil
        }
        if let candidate,
           let previous = displayed,
           previous.canNavigate(nowMillis: nowMillis),
           nowMillis - previous.uptimeMillis <= Self.accuracyHoldMillis,
           candidate.accuracy - previous.accuracy >= Self.accuracyDropMeters {
            return previous
        }
        displayed = candidate
        return candidate
    }

    mutating func clear() {
        newest = nil
        displayed = nil
    }
}

enum CampusHeadingSmoother {
    static func normalize(_ degrees: Double) -> Double {
        let mod = degrees.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    static func shortestTurn(from previous: Double, to heading: Double) -> Double {
        let raw = normalize(heading - previous + 180.0) - 180.0
        return raw == 180.0 ? -180.0 : raw
    }

    static func smooth(previous: Double?, next: Double, fraction: Double = 0.35) -> Double {
        guard let previous else { return normalize(next) }
        let clamped = min(1.0, max(0.0, fraction))
        return normalize(previous + shortestTurn(from: previous, to: next) * clamped)
    }
}

@MainActor
@Observable
final class CampusLocationFeed: NSObject, CLLocationManagerDelegate {
    private(set) var fix: CampusFix?
    private(set) var headingDegrees: Double?
    private(set) var status: CampusLocationStatus = .off

    var statusMessage: String { status.message }

    @ObservationIgnored var onFixUpdate: ((CampusFix?) -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var pendingSingleFix = false
    @ObservationIgnored private var continuousActive = false
    @ObservationIgnored private var selection = CampusFixSelection()

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 3
    }

    var usablePreviewPoint: CLLocationCoordinate2D? {
        guard let fix else { return nil }
        let age = currentUptimeMillis() - fix.uptimeMillis
        guard (0...60_000).contains(age) else { return nil }
        return CLLocationCoordinate2D(latitude: fix.point.lat, longitude: fix.point.lon)
    }

    func requestSingleFix() {
        guard !continuousActive else { return }
        pendingSingleFix = true
        status = .waiting
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        handleAuthorizationAndBegin()
    }

    func startContinuous() {
        pendingSingleFix = false
        guard !continuousActive else { return }
        continuousActive = true
        status = .waiting
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        handleAuthorizationAndBegin()
    }

    func stop(preserveMessage: Bool = false) {
        pendingSingleFix = false
        continuousActive = false
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        selection.clear()
        fix = nil
        headingDegrees = nil
        if !preserveMessage {
            status = .off
        }
        onFixUpdate?(nil)
    }

    private func handleAuthorizationAndBegin() {
        switch manager.authorizationStatus {
        case .notDetermined:
            // Foreground WhenInUse only; background location is never requested.
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        case .denied, .restricted:
            pendingSingleFix = false
            continuousActive = false
            status = .denied
            onFixUpdate?(nil)
        @unknown default:
            pendingSingleFix = false
            continuousActive = false
            status = .unavailable
            onFixUpdate?(nil)
        }
    }

    private func beginUpdates() {
        if continuousActive {
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() {
                manager.startUpdatingHeading()
            }
        } else if pendingSingleFix {
            manager.requestLocation()
        }
    }

    private func currentUptimeMillis() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard pendingSingleFix || continuousActive else { return }
            handleAuthorizationAndBegin()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        Task { @MainActor in
            guard continuousActive, newHeading.headingAccuracy >= 0 else { return }
            let raw = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
            guard raw.isFinite, raw >= 0 else { return }
            headingDegrees = CampusHeadingSmoother.smooth(previous: headingDegrees, next: raw)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard pendingSingleFix || continuousActive, let location = locations.last else { return }
            let nowMs = currentUptimeMillis()
            let ageSec = max(0.0, -location.timestamp.timeIntervalSinceNow)
            let fixUptimeMs = nowMs - Int64(ageSec * 1000.0)
            let isPrecise = manager.accuracyAuthorization == .fullAccuracy
            let movingBearing: Double? = (location.course >= 0 && location.course.isFinite
                && location.courseAccuracy >= 0 && location.courseAccuracy <= 35.0
                && location.speed >= 1.0 && location.speed.isFinite) ? location.course : nil

            guard location.horizontalAccuracy >= 0,
                  location.horizontalAccuracy <= 200,
                  location.coordinate.latitude >= -90, location.coordinate.latitude <= 90,
                  location.coordinate.longitude >= -180, location.coordinate.longitude <= 180 else {
                if !continuousActive {
                    pendingSingleFix = false
                    status = .lowAccuracy
                }
                return
            }

            let sample = CampusFix(
                point: MapPoint(lon: location.coordinate.longitude, lat: location.coordinate.latitude),
                accuracy: location.horizontalAccuracy,
                uptimeMillis: fixUptimeMs,
                precise: isPrecise,
                bearing: movingBearing
            )

            if continuousActive {
                selection.offer(sample)
                let chosen = selection.current(nowMillis: nowMs)
                fix = chosen
                if let chosen {
                    if !chosen.precise {
                        status = .approximate
                    } else if !chosen.canNavigate(nowMillis: nowMs) {
                        status = .lowAccuracy
                    } else {
                        status = .accurate
                    }
                } else {
                    status = .noFix
                }
                onFixUpdate?(chosen)
            } else if pendingSingleFix {
                pendingSingleFix = false
                if sample.accuracy > 100 {
                    fix = nil
                    status = .lowAccuracy
                    onFixUpdate?(nil)
                } else {
                    fix = sample
                    status = isPrecise ? .accurate : .approximate
                    onFixUpdate?(sample)
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard pendingSingleFix || continuousActive else { return }
            if !continuousActive {
                pendingSingleFix = false
                status = .noFix
            } else if fix == nil {
                status = .noFix
            }
            onFixUpdate?(fix)
        }
    }
}
