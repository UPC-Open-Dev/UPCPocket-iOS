import CoreLocation
import Observation
import UPCPocketKit

@MainActor
@Observable
final class CampusNavigationSession: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Phase: Equatable {
        case locating, permissionDenied, precisionRequired, joiningRoute, guiding, offRoute, arrived
        case unavailable(String)
    }

    let destination: MapPlace
    let campus: MapCampus
    let bike: Bool
    private(set) var phase: Phase = .locating
    private(set) var route: MapRoute?
    private(set) var fix: CLLocation?
    private(set) var bearing: Double?
    private(set) var step: CampusRouteProgress.Step?
    private(set) var remaining: Double?
    private(set) var minutesRemaining: Int?

    private let engine: CampusMap
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var running = false
    @ObservationIgnored private var requestedPermission = false
    @ObservationIgnored private var compassBearing: Double?
    @ObservationIgnored private var interfaceHeadingOffset: Double = 0
    @ObservationIgnored private var geometry: CampusRouteProgress?
    @ObservationIgnored private var progress: Double?
    @ObservationIgnored private var lastFixTime: Date?
    @ObservationIgnored private var lastAttempt: CLLocation?
    @ObservationIgnored private var offRouteSamples = 0

    init(engine: CampusMap, campus: MapCampus, destination: MapPlace, bike: Bool) {
        self.engine = engine
        self.campus = campus
        self.destination = destination
        self.bike = bike
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.headingFilter = 4
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        guard !running, phase != .arrived else { return }
        running = true
        phase = .locating
        if geometry == nil { lastAttempt = nil }
        updateAuthorization()
    }

    func pause() {
        running = false
        stopSensors()
        offRouteSamples = 0
    }

    func retry() {
        guard running, phase != .arrived else { return }
        if let fix, abs(fix.timestamp.timeIntervalSinceNow) <= 12 {
            plan(from: fix)
        } else {
            phase = .locating
            lastAttempt = nil
            updateAuthorization()
        }
    }

    func setHeadingOffset(_ degrees: Double) {
        guard degrees != interfaceHeadingOffset else { return }
        interfaceHeadingOffset = degrees
        bearing = nil
        updateBearing()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard running, phase != .arrived else { return }
        updateAuthorization()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running, phase != .arrived, let sample = locations.last,
              abs(sample.timestamp.timeIntervalSinceNow) <= 12,
              sample.horizontalAccuracy >= 0, sample.horizontalAccuracy <= 35 else { return }
        guard lastFixTime.map({ sample.timestamp > $0 }) ?? true else { return }
        let elapsed = lastFixTime.map { sample.timestamp.timeIntervalSince($0) } ?? 0
        lastFixTime = sample.timestamp
        fix = sample
        updateBearing()

        guard let geometry else {
            if lastAttempt.map({ sample.distance(from: $0) >= 18 }) ?? true { plan(from: sample) }
            return
        }
        updateProgress(on: geometry, from: sample, maximumAdvance: max(65, min(240, elapsed * 8 + 25)))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard running, phase != .arrived else { return }
        if (0...35).contains(heading.headingAccuracy) {
            compassBearing = heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading
        } else {
            compassBearing = nil
        }
        updateBearing()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard running, phase != .arrived else { return }
        if (error as? CLError)?.code == .denied {
            updateAuthorization()
        } else if fix == nil {
            phase = .unavailable("暂时无法获取位置。请到室外后重试。")
        }
    }

    private func updateAuthorization() {
        switch manager.authorizationStatus {
        case .notDetermined:
            guard !requestedPermission else { return }
            requestedPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            guard manager.accuracyAuthorization == .fullAccuracy else {
                stopSensors()
                phase = .precisionRequired
                return
            }
            if phase == .permissionDenied || phase == .precisionRequired { phase = .locating }
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        default:
            stopSensors()
            phase = .permissionDenied
        }
    }

    private func updateBearing() {
        let rawBearing: Double?
        if let compassBearing {
            rawBearing = compassBearing + interfaceHeadingOffset
        } else if let fix, fix.speed >= 1.2, fix.course >= 0, (0...35).contains(fix.courseAccuracy) {
            rawBearing = fix.course
        } else {
            rawBearing = nil
        }
        guard let rawBearing else {
            bearing = nil
            return
        }
        bearing = (rawBearing + 360).truncatingRemainder(dividingBy: 360)
    }

    private func stopSensors() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        fix = nil
        bearing = nil
        compassBearing = nil
    }

    private func plan(from sample: CLLocation) {
        lastAttempt = sample
        offRouteSamples = 0
        let result = engine.routePlaces(campus: campus.id, startPlaceId: nil, startPoint: point(sample),
                                        endPlaceId: destination.id, bike: bike)
        guard let newRoute = result.value, let newGeometry = CampusRouteProgress(route: newRoute) else {
            let message = result.error?.name == "INVALID_INPUT"
                ? "当前位置可能在校区范围外。进入校区后可重试。"
                : "附近道路暂未接入这条路线。走到已标注的道路后可重试。"
            phase = .unavailable(message)
            return
        }
        route = newRoute
        geometry = newGeometry
        progress = 0
        updateProgress(on: newGeometry, from: sample, maximumAdvance: 60)
    }

    private func updateProgress(on geometry: CampusRouteProgress, from sample: CLLocation, maximumAdvance: Double) {
        let position = geometry.position(at: point(sample), near: progress, maximumAdvance: maximumAdvance)
        let tolerance = max(24, sample.horizontalAccuracy * 1.4)
        if (progress ?? 0) <= 5, position.alongRoute < 8,
           position.distanceFromRoute > max(12, sample.horizontalAccuracy), position.distanceFromRoute <= 52 {
            phase = .joiningRoute
            showStep(on: geometry, at: 0)
            return
        }
        if position.distanceFromRoute > tolerance {
            offRouteSamples += 1
            guard offRouteSamples >= 3 else { return }
            if let lastAttempt, sample.timestamp.timeIntervalSince(lastAttempt.timestamp) >= 8,
               sample.distance(from: lastAttempt) >= 18 {
                plan(from: sample)
            } else if case .unavailable = phase {
                return
            } else {
                phase = .offRoute
            }
            return
        }
        offRouteSamples = 0
        let left = max(0, geometry.length - position.alongRoute)
        if left <= 14, position.distanceToEnd <= 15, sample.horizontalAccuracy <= 25 {
            phase = .arrived
            remaining = 0
            minutesRemaining = 0
            manager.stopUpdatingLocation()
            manager.stopUpdatingHeading()
            return
        }
        progress = position.alongRoute
        phase = .guiding
        showStep(on: geometry, at: position.alongRoute)
    }

    private func showStep(on geometry: CampusRouteProgress, at progress: Double) {
        let left = max(0, geometry.length - progress)
        remaining = left
        step = geometry.nextStep(after: progress)
        let fraction = geometry.length > 0 ? left / geometry.length : 0
        minutesRemaining = max(1, Int(ceil((route?.seconds ?? 0) * fraction / 60)))
    }

    private func point(_ sample: CLLocation) -> MapPoint {
        MapPoint(lon: sample.coordinate.longitude, lat: sample.coordinate.latitude)
    }
}
