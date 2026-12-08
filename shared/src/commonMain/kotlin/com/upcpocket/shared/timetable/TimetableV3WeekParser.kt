package com.upcpocket.shared.timetable

import com.upcpocket.core.schedule.TimetableDates
import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.core.schedule.TimetablePeriods
import com.upcpocket.core.schedule.TimetableTeachingWeeks
import kotlinx.datetime.LocalDate
import kotlinx.datetime.isoDayNumber
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject

internal const val MAX_TEACHING_WEEKS = 30

internal object TimetableV3WeekParser {
    private val cellPattern = Regex("c_([0-9]{1,2})")
    private val weekSeparator = Regex("[,，、;；\\s]+")
    private val spacedRange = Regex("\\s*([-~—－])\\s*")

    fun parse(
        days: JsonArray,
        weekdays: JsonArray,
        term: TimetableTerm,
        week: Int,
        fetchedAt: Long,
    ): TimetableWeek {
        if (days.size != 7 || weekdays.size != 7) protocolError()
        val start = parseTimetableDate(term.startDate)?.toEpochDays() ?: protocolError()
        val dates = weekdays.map { element -> element.text()?.let(::parseTimetableDate) ?: protocolError() }
        val epochDays = dates.map(LocalDate::toEpochDays)
        if (!TimetableDates.isConsecutiveWeek(epochDays) ||
            !TimetableDates.startsOnTeachingWeek(epochDays.first(), start, week)
        ) {
            protocolError()
        }
        val meetings = days.flatMapIndexed { offset, day ->
            readDay(day as? JsonObject ?: protocolError(), dates[offset], week, term.totalWeeks)
        }
        return TimetableWeek(term, week, dates.map(LocalDate::toString), meetings, fetchedAt)
    }

    private fun readDay(day: JsonObject, date: LocalDate, week: Int, totalWeeks: Int): List<TimetableMeeting> =
        day.entries.flatMap { (key, cell) ->
            if (!key.startsWith("c_")) return@flatMap emptyList()
            val cellPeriod = cellPattern.matchEntire(key)?.groupValues?.get(1)?.toInt() ?: protocolError()
            val rows = if (cell is JsonNull) emptyList() else cell as? JsonArray ?: protocolError()
            if (rows.isNotEmpty() && cellPeriod !in 1..14) protocolError()
            rows.flatMapIndexed { index, element ->
                val row = element as? JsonObject ?: protocolError()
                readMeeting(row, date, "$date/$key/$index", week, totalWeeks)
            }
        }.sortedWith(compareBy(TimetableMeeting::startPeriod, TimetableMeeting::endPeriod, TimetableMeeting::id))

    private fun readMeeting(
        row: JsonObject,
        date: LocalDate,
        rowId: String,
        week: Int,
        totalWeeks: Int,
    ): List<TimetableMeeting> {
        val name = row.requiredText("course_name")
        val weekLabel = row.requiredText("week")
        val teachingWeeks = readWeekNumbers(weekLabel, totalWeeks)
        if (week !in teachingWeeks) protocolError()
        val sourcePeriods = row.requiredArray("lessArr").map { element ->
            element.integralInt() ?: protocolError()
        }
        if (sourcePeriods.size > 64 || name.length > 256 || weekLabel.length > 256 ||
                listOf("teacher", "location").any { (row[it].text()?.length ?: 0) > 256 } ||
                (row["course_time"].text()?.length ?: 0) > 64) protocolError()
        val groups = TimetablePeriods.consecutiveRanges(sourcePeriods) ?: protocolError()
        return groups.map { periods ->
            TimetableMeeting(
                id = "$rowId/${periods.first}",
                courseId = row["course_id"].text(),
                name = name,
                date = date.toString(),
                isoWeekday = date.dayOfWeek.isoDayNumber,
                startPeriod = periods.first,
                endPeriod = periods.last,
                sourcePeriods = sourcePeriods,
                teachingWeeks = teachingWeeks,
                weekLabel = weekLabel,
                weekType = row["week_type"].text(),
                teacher = row["teacher"].text(),
                location = row["location"].text(),
                credit = row["credit"].text(),
                courseType = row["course_type"].text(),
                examType = row["khfs"].text(),
                importedClock = if (groups.size == 1) importClock(row["course_time"].text()) else null,
            )
        }
    }

    private val clockRange = Regex("([0-9]{1,2})\\s*[:：]\\s*([0-9]{2})\\s*[~～–—-]\\s*([0-9]{1,2})\\s*[:：]\\s*([0-9]{2})")

    private fun importClock(raw: String?): String? {
        val values = clockRange.matchEntire(raw ?: "")?.groupValues?.drop(1)?.map(String::toInt) ?: return null
        val (startHour, startMinute, endHour, endMinute) = values
        val start = startHour * 60 + startMinute
        val end = endHour * 60 + endMinute
        if (startMinute >= 60 || endMinute >= 60 || start >= end || end > 1440) return null
        return values.chunked(2).joinToString("–") { pair -> pair.joinToString(":") { it.toString().padStart(2, '0') } }
    }

    private fun readWeekNumbers(label: String, totalWeeks: Int): List<Int> {
        val tokens = label.replace(spacedRange, "$1").split(weekSeparator)
            .filter(String::isNotEmpty).map { it.removeSuffix("周") }
        return TimetableTeachingWeeks.expand(tokens, totalWeeks) ?: protocolError()
    }
}
