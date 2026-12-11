import Observation
import SwiftUI

@MainActor @Observable
final class CampusDisplayClock {
    private(set) var day: String
    private(set) var period: HomeDayPeriod
    private(set) var minute: Int

    init(now: Date = .now) {
        let minute = CampusClock.minuteOfDay(now)
        day = CampusClock.day(now)
        self.minute = minute
        period = HomeDayPeriod.forHour(minute / 60)
    }

    func update(_ now: Date) {
        let currentDay = CampusClock.day(now)
        let currentMinute = CampusClock.minuteOfDay(now)
        if day != currentDay { day = currentDay }
        if minute != currentMinute { minute = currentMinute }
        let currentPeriod = HomeDayPeriod.forHour(currentMinute / 60)
        if period != currentPeriod { period = currentPeriod }
    }

    func run() async {
        while !Task.isCancelled {
            let now = Date.now
            update(now)
            let nextMinute = CampusClock.calendar.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
            do {
                try await Task.sleep(for: .seconds(max(0.01, nextMinute.timeIntervalSinceNow)))
            } catch {
                return
            }
        }
    }
}

struct CampusClockReading<Value, Content: View>: View {
    let clock: CampusDisplayClock
    let read: (CampusDisplayClock) -> Value
    @ViewBuilder let content: (Value) -> Content

    var body: some View { content(read(clock)) }
}
