import Foundation
import Observation

@MainActor
@Observable
final class ClassroomModel {
    private(set) var preferredCampus: CampusChoice
    private(set) var filters: ClassroomFilters
    private(set) var mode: ClassroomQueryMode = .preset
    private(set) var buildings = [ClassroomFilters.allBuildings]
    private(set) var availability: LoadPhase<ClassroomAvailability> = .idle
    private(set) var latestResult: ClassroomAvailability?
    private(set) var isLoading = false
    private(set) var lastError: PocketIssue?

    @ObservationIgnored private let service: any ClassroomService
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var queryID = UUID()
    @ObservationIgnored private var activeQuery: ClassroomFilters?

    private static let campusKey = "preferredCampus"

    init(service: any ClassroomService, defaults: UserDefaults = .standard, now: Date = .now) {
        let preferred = defaults.string(forKey: Self.campusKey).flatMap(CampusChoice.init(rawValue:)) ?? .tangdaowan
        self.service = service
        self.defaults = defaults
        self.preferredCampus = preferred
        self.filters = ClassroomFilters(campus: preferred, day: CampusClock.day(now))
    }

    var matchingResult: ClassroomAvailability? {
        guard !filters.periods.isEmpty, let latestResult else { return nil }
        return latestResult.query == filters ? latestResult : nil
    }

    var hasCurrentResult: Bool { matchingResult != nil }

    func setPreferredCampus(_ campus: CampusChoice) {
        preferredCampus = campus
        defaults.set(campus.rawValue, forKey: Self.campusKey)
        selectCampus(campus)
    }

    func selectCampus(_ campus: CampusChoice) {
        guard campus != filters.campus else { return }
        invalidateInFlight()
        filters.campus = campus
        filters.building = ClassroomFilters.allBuildings
        buildings = [ClassroomFilters.allBuildings]
        latestResult = nil
        lastError = nil
        availability = .idle
    }

    func selectDate(_ date: Date) {
        let day = CampusClock.day(date)
        guard day != filters.day else { return }
        invalidateInFlight()
        filters.day = day
        lastError = nil
        syncAvailabilityWithCurrentFilter()
    }

    func moveDate(by days: Int) {
        guard let nextDay = CampusClock.addingDays(days, to: filters.day), nextDay != filters.day else { return }
        invalidateInFlight()
        filters.day = nextDay
        lastError = nil
        syncAvailabilityWithCurrentFilter()
    }

    func selectBuilding(_ building: String) {
        guard building != filters.building, buildings.contains(building) else { return }
        invalidateInFlight()
        filters.building = building
        lastError = nil
        syncAvailabilityWithCurrentFilter()
    }

    func togglePeriod(_ period: Int) {
        guard (1...13).contains(period) else { return }
        invalidateInFlight()
        if filters.periods.remove(period) == nil { filters.periods.insert(period) }
        lastError = nil
        syncAvailabilityWithCurrentFilter()
    }

    func choosePreset(_ group: ClassroomPeriodGroup) {
        invalidateInFlight()
        let next = mode == .custom
            ? group.periods
            : ClassroomPresentation.toggleGroup(selected: filters.periods, group: group)
        mode = .preset
        filters.periods = next
        lastError = nil
        syncAvailabilityWithCurrentFilter()
    }

    func applyDetailedFilters(
        building: String,
        periods: Set<Int>,
        customPeriodsExplicitlySelected: Bool = false
    ) {
        let normalizedPeriods = Set(periods.filter { (1...13).contains($0) })
        let trimmedBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedBuilding = trimmedBuilding.isEmpty ? ClassroomFilters.allBuildings : trimmedBuilding
        let buildingChanged = filters.building != normalizedBuilding
        let periodsChanged = filters.periods != normalizedPeriods
        let enterCustomMode = periodsChanged || customPeriodsExplicitlySelected
        guard buildingChanged || periodsChanged || (enterCustomMode && mode != .custom) else { return }

        if buildingChanged || periodsChanged {
            invalidateInFlight()
            lastError = nil
        }
        filters.building = normalizedBuilding
        filters.periods = normalizedPeriods
        if enterCustomMode {
            mode = .custom
        }
        if buildingChanged || periodsChanged {
            syncAvailabilityWithCurrentFilter()
        }
    }

    func prepareForVisit(now: Date = .now) async {
        let today = CampusClock.day(now)
        if latestResult == nil && filters.day != today {
            invalidateInFlight()
            filters.day = today
            lastError = nil
            syncAvailabilityWithCurrentFilter()
        }
        await autoQueryIfNeeded()
    }

    func autoQueryIfNeeded() async {
        guard mode == .preset, !filters.periods.isEmpty else { return }
        if isLoading && activeQuery == filters { return }
        if matchingResult != nil { return }
        await query()
    }

    func query() async {
        guard !filters.periods.isEmpty else { return }
        if isLoading && activeQuery == filters { return }
        let request = filters
        let id = UUID()
        queryID = id
        activeQuery = request
        isLoading = true
        lastError = nil
        if matchingResult == nil {
            availability = .loading
        }

        let response = await service.query(request)
        guard id == queryID else { return }

        activeQuery = nil
        isLoading = false

        switch response {
        case .success(let rawResult):
            let stamped = ClassroomAvailability(
                buildings: rawResult.buildings,
                rooms: rawResult.rooms,
                fetchedAt: rawResult.fetchedAt,
                query: rawResult.query ?? request
            )
            var nextBuildings = stamped.buildings.isEmpty ? [ClassroomFilters.allBuildings] : stamped.buildings
            if !nextBuildings.contains(ClassroomFilters.allBuildings) {
                nextBuildings.insert(ClassroomFilters.allBuildings, at: 0)
            }
            if !nextBuildings.contains(request.building) {
                nextBuildings.append(request.building)
            }
            buildings = nextBuildings
            latestResult = stamped
            lastError = nil
            availability = .ready(stamped)
        case .failure(let issue):
            lastError = issue
            if let preserved = matchingResult {
                availability = .ready(preserved)
            } else {
                availability = .failed(issue)
            }
        }
    }

    private func invalidateInFlight() {
        queryID = UUID()
        activeQuery = nil
        isLoading = false
    }

    private func syncAvailabilityWithCurrentFilter() {
        if let matched = matchingResult {
            availability = .ready(matched)
        } else {
            availability = .idle
        }
    }
}
