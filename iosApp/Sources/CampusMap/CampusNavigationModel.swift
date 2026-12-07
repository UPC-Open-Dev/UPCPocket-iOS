import Foundation
import Observation
import UPCPocketKit

private final class BundledCampusMapCache: @unchecked Sendable {
    static let shared = BundledCampusMapCache()
    private let lock = NSLock()
    private var cached: CampusMap?

    func getIfLoaded() -> CampusMap? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    func getOrLoad(_ loader: () -> CampusMap?) -> CampusMap? {
        lock.lock()
        if let cached {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let loaded = loader() else { return nil }
        lock.lock()
        if cached == nil {
            cached = loaded
        }
        let resolved = cached
        lock.unlock()
        return resolved
    }
}

private struct UncheckedCampusMapBox: @unchecked Sendable {
    let value: CampusMap?
}

private struct UncheckedRouteResultBox: @unchecked Sendable {
    let value: PocketResult<MapRoute>
}

@MainActor
@Observable
final class CampusNavigationModel {
    enum NavigationStatus: Equatable, Sendable {
        case idle
        case planning
        case ready
        case navigating
        case waitingLocation
        case rerouting
        case arrived
        case noRoute
        case navigationNoRoute
    }

    private static let offRouteConfirmCount = 3
    private static let offRouteConfirmWindowMillis: Int64 = 4_000
    private static let rerouteCooldownMillis: Int64 = 15_000
    private static let recoveryMinIntervalMillis: Int64 = 4_000

    private(set) var engine: CampusMap?
    private(set) var didLoad = false
    private(set) var campus: CampusChoice
    var query = "" {
        didSet {
            if query != oldValue {
                refreshSearchResults()
            }
        }
    }
    private(set) var searchResults: [MapPlace] = []
    private(set) var start: MapPlace?
    private(set) var end: MapPlace?
    private(set) var useLocation = false
    private(set) var bike = false
    private(set) var route: MapRoute?
    private(set) var tracker: CampusRouteTracker?
    private(set) var status: NavigationStatus = .idle
    private(set) var guidance: CampusGuidance?
    private(set) var routeProgressMeters: Double?
    private(set) var notice: String?
    private(set) var offerWalking = false
    private(set) var unresolvedRequest: CampusMapRequest?
    private(set) var latestFix: CampusFix?
    private(set) var previewRouteRevision = 0

    @ObservationIgnored private let nowMillis: () -> Int64
    @ObservationIgnored private let engineLoader: () -> CampusMap?
    @ObservationIgnored private let usesBundledEngineLoader: Bool
    @ObservationIgnored private let asyncRouting: Bool
    @ObservationIgnored private let customPlanner: ((String, String?, MapPoint?, String, Bool, String?) -> PocketResult<MapRoute>)?

    @ObservationIgnored private var plannedFrom: MapPoint?
    @ObservationIgnored private var startPending = false
    @ObservationIgnored private var following: CampusRouteTracker?
    @ObservationIgnored private var lastProcessedFixMillis: Int64 = 0
    @ObservationIgnored private var lastMatchedFixMillis: Int64 = 0
    @ObservationIgnored private var offRouteCount = 0
    @ObservationIgnored private var firstOffRouteMillis: Int64 = 0
    @ObservationIgnored private var lastRerouteMillis: Int64?
    @ObservationIgnored private var arrivalFixes = 0
    @ObservationIgnored private var planGeneration: UInt64 = 0
    @ObservationIgnored private var planTask: Task<Void, Never>?

    init(
        preferredCampus: CampusChoice,
        nowMillis: @escaping () -> Int64 = { Int64(ProcessInfo.processInfo.systemUptime * 1000.0) },
        engineLoader: (() -> CampusMap?)? = nil,
        customPlanner: ((String, String?, MapPoint?, String, Bool, String?) -> PocketResult<MapRoute>)? = nil,
        asyncRouting: Bool = false
    ) {
        self.campus = preferredCampus
        self.nowMillis = nowMillis
        self.usesBundledEngineLoader = (engineLoader == nil)
        self.engineLoader = engineLoader ?? { CampusNavigationModel.loadBundledMap() }
        self.customPlanner = customPlanner
        self.asyncRouting = asyncRouting
    }

    var campusData: MapCampus? {
        let code = campus == .tangdaowan ? "tdw" : "gzk"
        return engine?.campuses.first { $0.id == code }
    }

    var isActiveNavigation: Bool {
        switch status {
        case .navigating, .waitingLocation, .rerouting, .arrived, .navigationNoRoute: true
        case .idle, .planning, .ready, .noRoute: false
        }
    }

    var requiresContinuousLocation: Bool {
        switch status {
        case .navigating, .waitingLocation, .rerouting, .navigationNoRoute: true
        case .idle, .planning, .ready, .arrived, .noRoute: startPending
        }
    }

    var routeProgressPosition: CampusRoutePosition? {
        guard isActiveNavigation, let tracker, let routeProgressMeters else { return nil }
        return tracker.positionAt(alongMeters: routeProgressMeters)
    }

    func load(initialRequest: CampusMapRequest?) {
        guard !didLoad else { return }
        defer { didLoad = true }
        engine = engineLoader()
        applyInitialRequest(initialRequest)
        refreshSearchResults()
    }

    func loadAsync(initialRequest: CampusMapRequest?) async {
        guard !didLoad else { return }
        let loaded: CampusMap?
        if usesBundledEngineLoader {
            if let cached = BundledCampusMapCache.shared.getIfLoaded() {
                loaded = cached
            } else {
                loaded = await Task.detached(priority: .userInitiated) {
                    UncheckedCampusMapBox(value: Self.loadBundledMap())
                }.value.value
            }
        } else {
            loaded = engineLoader()
        }
        guard !Task.isCancelled, !didLoad else { return }
        didLoad = true
        engine = loaded
        applyInitialRequest(initialRequest)
        refreshSearchResults()
    }

    private func applyInitialRequest(_ initialRequest: CampusMapRequest?) {
        guard let engine, let initialRequest else { return }

        switch initialRequest {
        case .exact(let targetCampus, let placeId, _):
            let code = targetCampus == .tangdaowan ? "tdw" : "gzk"
            if let place = engine.resolvePlace(campus: code, placeId: placeId) {
                campus = targetCampus
                end = place
                unresolvedRequest = nil
            } else {
                campus = targetCampus
                unresolvedRequest = initialRequest
                notice = "地图暂未精准定位“\(initialRequest.displayLabel)”，请在下方搜索附近地点。"
            }
        case .timetableText(let raw):
            if let match = engine.resolveTimetablePlace(raw: raw) {
                campus = match.campusId == "gzk" ? .guzhenkou : .tangdaowan
                end = match.place
                unresolvedRequest = nil
            } else {
                query = raw
                unresolvedRequest = initialRequest
                notice = "暂未自动匹配课程地点“\(raw)”，请核对或手动选择校内建筑。"
            }
        }
    }

    private func refreshSearchResults() {
        guard let engine, let campusData else {
            searchResults = []
            return
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            return
        }
        searchResults = Array(engine.search(campus: campusData.id, query: query).prefix(30))
    }

    func selectCampus(_ next: CampusChoice) {
        guard campus != next else { return }
        cancelPendingPlan()
        campus = next
        resetNavigationState()
        start = nil
        end = nil
        useLocation = false
        query = ""
        searchResults = []
        route = nil
        tracker = nil
        status = .idle
        notice = nil
        offerWalking = false
        unresolvedRequest = nil
    }

    func choosePlace(_ place: MapPlace, asStart: Bool) {
        resetNavigationState()
        if asStart {
            start = place
            useLocation = false
        } else {
            end = place
            unresolvedRequest = nil
        }
        clearRouteState()
    }

    func useCurrentLocationStart() {
        resetNavigationState()
        useLocation = true
        start = nil
        clearRouteState()
    }

    func setBike(_ enabled: Bool) {
        guard bike != enabled, following == nil else { return }
        let shouldReplan = (status == .ready || status == .noRoute)
        resetNavigationState()
        bike = enabled
        clearRouteState()
        if shouldReplan {
            planPreview()
        }
    }

    func planPreview() {
        clearRouteState()
        resetNavigationState()
        guard let engine, let data = campusData, let end else {
            status = .noRoute
            notice = "请选择起点和终点。"
            return
        }
        if !useLocation && start?.id == end.id {
            status = .noRoute
            notice = "请分别选择不同的起点和终点。"
            return
        }
        let now = nowMillis()
        let originPoint: MapPoint?
        if useLocation {
            guard let fix = latestFix, fix.canNavigate(nowMillis: now) else {
                status = .noRoute
                notice = "请开启精确定位并等待定位稳定，或手动选择校内起点。"
                return
            }
            originPoint = fix.point
        } else {
            guard start != nil else {
                status = .noRoute
                notice = "请选择起点，或先获取当前位置。"
                return
            }
            originPoint = nil
        }

        executePlan(
            engine: engine,
            campusID: data.id,
            startPlaceID: useLocation ? nil : start?.id,
            startPoint: originPoint,
            endPlaceID: end.id,
            bikeMode: bike,
            forNavigation: false,
            startFromPlace: !useLocation,
            preferredEntranceID: nil
        )
    }

    func startNavigation(currentFix: CampusFix?) {
        if let currentFix {
            latestFix = currentFix
        }
        guard status == .ready || startPending, let engine, let data = campusData, end != nil else { return }
        let now = nowMillis()
        guard let fix = latestFix, fix.canNavigate(nowMillis: now) else {
            startPending = true
            status = .waitingLocation
            notice = "正在等待精确定位…"
            return
        }
        startPending = false
        guard engine.insideCampus(campus: data.id, point: fix.point) else {
            status = .ready
            notice = "进入当前校区范围后即可开始导航。"
            return
        }
        let usesCurrentOrigin = useLocation && plannedFrom.map { CampusGeoMath.distanceMeters($0, fix.point) <= 12.0 } == true
        if !usesCurrentOrigin || route == nil {
            recalculate(using: fix, preferredEntranceID: route?.destinationEntranceId)
            return
        }
        if let route {
            startFollowing(route: route, bikeRequested: bike)
            updatePosition(fix)
        }
    }

    func stopNavigation() {
        resetNavigationState()
        guidance = nil
        routeProgressMeters = nil
        notice = nil
        status = route == nil ? .idle : .ready
    }

    func retryReroute() {
        let now = nowMillis()
        guard let fix = latestFix, fix.canNavigate(nowMillis: now) else {
            status = .waitingLocation
            notice = "正在等待精确定位…"
            return
        }
        recalculate(using: fix, preferredEntranceID: following?.destinationEntranceId ?? route?.destinationEntranceId)
    }

    func updatePosition(_ fix: CampusFix?) {
        let timestamp = nowMillis()
        let fresh = fix.flatMap { sample -> CampusFix? in
            let age = timestamp - sample.uptimeMillis
            return (0...CampusFix.maxDisplayAgeMillis).contains(age) ? sample : nil
        }
        latestFix = fresh
        let usable = fresh.flatMap { $0.canNavigate(nowMillis: timestamp) ? $0 : nil }

        if startPending, usable != nil {
            startNavigation(currentFix: usable)
            return
        }

        if status == .rerouting { return }

        guard let active = following else {
            if status == .navigationNoRoute,
               let usable,
               let engine,
               let data = campusData,
               let end,
               let lastRerouteMillis,
               usable.uptimeMillis - lastRerouteMillis >= Self.recoveryMinIntervalMillis,
               plannedFrom.map({ CampusGeoMath.distanceMeters($0, usable.point) >= max(15.0, usable.accuracy) }) == true {
                executePlan(
                    engine: engine,
                    campusID: data.id,
                    startPlaceID: nil,
                    startPoint: usable.point,
                    endPlaceID: end.id,
                    bikeMode: bike,
                    forNavigation: true,
                    startFromPlace: false,
                    preferredEntranceID: route?.destinationEntranceId
                )
            }
            return
        }

        guard let engine, let data = campusData else { return }
        guard let usable else {
            clearOffRoute()
            arrivalFixes = 0
            status = .waitingLocation
            notice = "定位暂不可用，导航已暂停"
            guidance = nil
            return
        }
        guard engine.insideCampus(campus: data.id, point: usable.point) else {
            clearOffRoute()
            arrivalFixes = 0
            status = .waitingLocation
            notice = "已离开当前校区，导航已暂停"
            guidance = nil
            return
        }
        if usable.uptimeMillis <= lastProcessedFixMillis { return }
        let elapsedSeconds = lastMatchedFixMillis == 0 ? 0.0 : Double(usable.uptimeMillis - lastMatchedFixMillis) / 1000.0
        lastProcessedFixMillis = usable.uptimeMillis

        if active.startFromEntrance && routeProgressMeters == nil && engine.isInsideBuilding(campus: data.id, point: usable.point) {
            clearOffRoute()
            status = .navigating
            notice = "请从楼门走到室外，路线将随定位更新"
            guidance = nil
            return
        }

        let previousProgress = routeProgressMeters ?? 0.0
        guard let match = active.match(
            point: usable.point,
            previousMeters: previousProgress,
            accuracy: usable.accuracy,
            elapsedSeconds: elapsedSeconds,
            bearing: usable.bearing
        ) else {
            noteOffRoute(fix: usable)
            return
        }

        lastMatchedFixMillis = usable.uptimeMillis
        clearOffRoute()
        let nextProgress = max(previousProgress, match.alongMeters)
        let nextGuidance = active.guidance(along: nextProgress)
        let walkedPastHandoff = active.walkFromMeters.map { nextProgress > $0 } ?? true
        let nearDestination = walkedPastHandoff
            && nextGuidance.remainingMeters < 14.0
            && (active.points.last.map { CampusGeoMath.distanceMeters(usable.point, $0) < 18.0 } ?? false)
        arrivalFixes = nearDestination ? arrivalFixes + 1 : 0

        if arrivalFixes >= 2 {
            let finalNotice = active.arrivalNotice
            resetNavigationState()
            status = .arrived
            guidance = nil
            routeProgressMeters = active.totalMeters
            notice = finalNotice
        } else {
            status = .navigating
            guidance = nextGuidance
            routeProgressMeters = nextProgress
            notice = nil
        }
    }

    private func noteOffRoute(fix: CampusFix) {
        arrivalFixes = 0
        if offRouteCount == 0 {
            firstOffRouteMillis = fix.uptimeMillis
        }
        offRouteCount += 1
        if status != .navigationNoRoute {
            let joining = routeProgressMeters == nil
            status = joining ? .navigating : .waitingLocation
            notice = joining ? "请沿可通行道路出发，路线将随定位更新" : "正在确认你是否偏离路线"
            guidance = nil
        }
        let sinceLastReroute = lastRerouteMillis.map { fix.uptimeMillis - $0 } ?? Int64.max
        if offRouteCount >= Self.offRouteConfirmCount
            && fix.uptimeMillis - firstOffRouteMillis >= Self.offRouteConfirmWindowMillis
            && sinceLastReroute >= Self.rerouteCooldownMillis {
            recalculate(using: fix, preferredEntranceID: following?.destinationEntranceId)
        }
    }

    private func recalculate(using fix: CampusFix, preferredEntranceID: String?) {
        guard status != .rerouting,
              let engine,
              let data = campusData,
              let end,
              engine.insideCampus(campus: data.id, point: fix.point) else { return }
        let modeBike = following?.modeIsBike(at: routeProgressMeters ?? 0.0) ?? bike
        lastRerouteMillis = fix.uptimeMillis
        clearOffRoute()
        useLocation = true
        start = nil
        executePlan(
            engine: engine,
            campusID: data.id,
            startPlaceID: nil,
            startPoint: fix.point,
            endPlaceID: end.id,
            bikeMode: modeBike,
            forNavigation: true,
            startFromPlace: false,
            preferredEntranceID: preferredEntranceID
        )
    }

    private func executePlan(
        engine: CampusMap,
        campusID: String,
        startPlaceID: String?,
        startPoint: MapPoint?,
        endPlaceID: String,
        bikeMode: Bool,
        forNavigation: Bool,
        startFromPlace: Bool,
        preferredEntranceID: String?
    ) {
        cancelPendingPlan()
        plannedFrom = startPoint
        status = forNavigation ? .rerouting : .planning
        notice = forNavigation ? "正在从当前位置重新规划路线…" : "正在规划路线…"

        if let customPlanner {
            let result = customPlanner(campusID, startPlaceID, startPoint, endPlaceID, bikeMode, preferredEntranceID)
            applyPlanResult(result, bikeMode: bikeMode, forNavigation: forNavigation, startFromPlace: startFromPlace)
            return
        }

        if asyncRouting {
            let generation = planGeneration
            let campusBox = UncheckedCampusMapBox(value: engine)
            let startPointBox = startPoint.map { MapPoint(lon: $0.lon, lat: $0.lat) }
            let startLat = startPointBox?.lat
            let startLon = startPointBox?.lon
            planTask = Task { [weak self] in
                let boxed = await Task.detached(priority: .userInitiated) {
                    let pt: MapPoint? = if let startLon, let startLat { MapPoint(lon: startLon, lat: startLat) } else { nil }
                    let res = campusBox.value!.routePlacesWithPreference(
                        campus: campusID,
                        startPlaceId: startPlaceID,
                        startPoint: pt,
                        endPlaceId: endPlaceID,
                        bike: bikeMode,
                        preferredEntranceId: preferredEntranceID
                    )
                    return UncheckedRouteResultBox(value: res)
                }.value
                guard let self, !Task.isCancelled, self.planGeneration == generation,
                      self.campusData?.id == campusID, self.end?.id == endPlaceID else {
                    return
                }
                self.planTask = nil
                self.applyPlanResult(boxed.value, bikeMode: bikeMode, forNavigation: forNavigation, startFromPlace: startFromPlace)
            }
            return
        }

        let result = engine.routePlacesWithPreference(
            campus: campusID,
            startPlaceId: startPlaceID,
            startPoint: startPoint,
            endPlaceId: endPlaceID,
            bike: bikeMode,
            preferredEntranceId: preferredEntranceID
        )
        applyPlanResult(result, bikeMode: bikeMode, forNavigation: forNavigation, startFromPlace: startFromPlace)
    }

    private func applyPlanResult(
        _ result: PocketResult<MapRoute>,
        bikeMode: Bool,
        forNavigation: Bool,
        startFromPlace: Bool
    ) {
        guard let planned = result.value else {
            following = nil
            tracker = nil
            route = nil
            guidance = nil
            routeProgressMeters = nil
            let code = result.error?.name ?? ""
            if code == "INVALID_INPUT" {
                status = forNavigation ? .navigationNoRoute : .noRoute
                notice = "当前起点或终点不在已录入的校区范围内，请重新选择。"
            } else {
                offerWalking = !forNavigation && bikeMode && code == "CACHE_MISSING"
                status = forNavigation ? .navigationNoRoute : .noRoute
                notice = offerWalking
                    ? "没有可用的骑行路线，可以尝试步行。"
                    : (startFromPlace ? "附近缺少可连接的路线，请试一个附近的地点。" : "当前位置附近未找到可用路线，请走至室外道路后重试。")
            }
            return
        }

        route = planned
        offerWalking = false
        let newTracker = CampusRouteTracker(route: planned, bikeRequested: bikeMode, destinationName: end?.name)
        tracker = newTracker

        if forNavigation {
            startFollowing(route: planned, bikeRequested: bikeMode, existingTracker: newTracker)
            updatePosition(latestFix)
            return
        }

        status = .ready
        var summary = "路线约 \(Int(planned.meters)) 米，\(Int(ceil(planned.seconds / 60))) 分钟。"
        if let entrance = planned.destinationEntrance { summary += " 终点：\(entrance)。" }
        if planned.bikeFromIndex > 0 { summary += " 请步行至蓝色上车点。" }
        if planned.walkFromIndex >= 0 { summary += " 请在橙色标记处下车步行。" }
        if planned.startFromEntrance { summary += " 路线从楼外道路出发，开始导航后将跟随当前位置。" }
        summary += " 路线从已有道路开始，现场请留意通行条件。"
        notice = summary
        previewRouteRevision &+= 1
    }

    private func startFollowing(route: MapRoute, bikeRequested: Bool, existingTracker: CampusRouteTracker? = nil) {
        let activeTracker = existingTracker ?? CampusRouteTracker(route: route, bikeRequested: bikeRequested, destinationName: end?.name)
        tracker = activeTracker
        following = activeTracker
        lastProcessedFixMillis = 0
        lastMatchedFixMillis = 0
        arrivalFixes = 0
        clearOffRoute()
        status = .navigating
        guidance = nil
        routeProgressMeters = nil
        notice = activeTracker.startFromEntrance ? "请从楼门走到室外，路线将随定位更新" : nil
    }

    private func clearRouteState() {
        cancelPendingPlan()
        route = nil
        tracker = nil
        guidance = nil
        routeProgressMeters = nil
        notice = nil
        offerWalking = false
        status = .idle
    }

    private func resetNavigationState() {
        cancelPendingPlan()
        plannedFrom = nil
        startPending = false
        following = nil
        lastProcessedFixMillis = 0
        lastMatchedFixMillis = 0
        arrivalFixes = 0
        lastRerouteMillis = nil
        clearOffRoute()
    }

    private func cancelPendingPlan() {
        planGeneration &+= 1
        planTask?.cancel()
        planTask = nil
    }

    private func clearOffRoute() {
        offRouteCount = 0
        firstOffRouteMillis = 0
    }

    nonisolated static func loadBundledMap() -> CampusMap? {
        BundledCampusMapCache.shared.getOrLoad {
            guard let url = Bundle.main.url(
                forResource: "campus_map",
                withExtension: "json",
                subdirectory: "CampusMapResources"
            ),
                  let raw = try? String(contentsOf: url, encoding: .utf8) else {
                return nil
            }
            return CampusMap.companion.parse(raw: raw).value
        }
    }
}
