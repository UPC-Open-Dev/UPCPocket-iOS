package com.upcpocket.shared.timetable

import com.upcpocket.core.schedule.TimetableBellTimes
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable

@Serializable
@ConsistentCopyVisibility
data class TimetableTerm internal constructor(
    val year: String,
    val term: String,
    val label: String,
    val startDate: String,
    val totalWeeks: Int,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableIndex internal constructor(
    val terms: List<TimetableTerm>,
    val currentTerm: TimetableTerm?,
    val currentWeek: Int?,
    val fetchedAtEpochMillis: Long,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableWeek internal constructor(
    val term: TimetableTerm,
    val week: Int,
    val dates: List<String>,
    val meetings: List<TimetableMeeting>,
    val fetchedAtEpochMillis: Long,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableMeeting internal constructor(
    val id: String,
    val courseId: String?,
    val name: String,
    val date: String,
    val isoWeekday: Int,
    val startPeriod: Int,
    val endPeriod: Int,
    val sourcePeriods: List<Int>,
    val teachingWeeks: List<Int>,
    val weekLabel: String,
    val weekType: String?,
    val teacher: String?,
    val location: String?,
    val credit: String?,
    val courseType: String?,
    val examType: String?,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val importedClock: String? = null,
)

class TimetablePeriod internal constructor(val startsAt: String, val endsAt: String)

object TimetableBellSchedule {
    /** Campus local clock in Asia/Shanghai. Periods 13 and 14 have no confirmed times. */
    fun timeForPeriod(period: Int): TimetablePeriod? {
        val time = TimetableBellTimes.timeForPeriod(period) ?: return null
        return TimetablePeriod(formatMinute(time.startMinute), formatMinute(time.endMinute))
    }

    private fun formatMinute(minute: Int): String =
        "${(minute / 60).toString().padStart(2, '0')}:${(minute % 60).toString().padStart(2, '0')}"
}
