import UPCPocketKit

enum TimetableBellTable {
    private static let bellTimes: [BellTime?] = {
        let schedule = TimetableBellSchedule.shared
        return WeekLayout.periods.map { period in
            schedule.timeForPeriod(period: Int32(period)).map {
                BellTime(startsAt: $0.startsAt, endsAt: $0.endsAt)
            }
        }
    }()

    static func time(for period: Int) -> BellTime? {
        guard WeekLayout.periods.contains(period) else { return nil }
        return Self.bellTimes[period - WeekLayout.periods.lowerBound]
    }
}
