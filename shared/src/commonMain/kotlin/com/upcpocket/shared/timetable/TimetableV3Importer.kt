package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.integralInt
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.pocketResult
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** Parses a user-supplied V3 export. Does not use school credentials, networking or the online cache. */
object TimetableV3Importer {
    fun parse(raw: String, importedAtEpochMillis: Long): PocketResult<ImportedTimetable> = pocketResult {
        if (raw.length > MAX_BYTES || raw.encodeToByteArray().size > MAX_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
        if ('\uFFFD' in raw) invalid()
        val root = try {
            Json.parseToJsonElement(raw.removePrefix("\uFEFF")) as? JsonObject
        } catch (_: SerializationException) {
            null
        } ?: invalid()
        if (root.strictInt("version") != 3 || root.string("encoding") != "UTF-8") invalid()
        val metadata = root["term"] as? JsonObject ?: invalid()
        val year = metadata.string("year")?.trim()?.takeIf { it.length in 1..40 } ?: invalid()
        val code = metadata.string("term")?.trim()?.takeIf { it.length in 1..20 } ?: invalid()
        val start = metadata.string("startDay")?.let(::schoolDate) ?: invalid()
        val count = metadata.strictInt("totalWeeks")?.takeIf { it in 1..MAX_TEACHING_WEEKS } ?: invalid()
        val label = when (code) { "1" -> "秋季"; "2" -> "春季"; "3" -> "夏季"; else -> "第${code}学期" }
        val term = TimetableTerm(year, code, "$year $label", start.toString(), count)
        if ((root["errors"] as? JsonArray)?.isEmpty() != true) invalid()
        val entries = (root["weeks"] as? JsonArray)?.takeIf { it.size == count } ?: invalid()
        val weeks = mutableMapOf<Int, TimetableWeek>()
        var total = 0
        for (entry in entries) {
            val row = entry as? JsonObject ?: invalid()
            val number = row.strictInt("week")?.takeIf { it in 1..count && it !in weeks } ?: invalid()
            val classes = (row["classes"] as? JsonArray)?.takeIf { it.size == 7 } ?: invalid()
            val dates = (row["dates"] as? JsonArray)?.takeIf { it.size == 7 } ?: invalid()
            val week = TimetableProtocol.parseWeek(classes, dates, term, number, importedAtEpochMillis, imported = true)
            total += week.meetings.size
            if (total > 10_000) fail(PocketError.RESPONSE_TOO_LARGE)
            weeks[number] = week
        }
        ImportedTimetable(term, weeks.values.sortedBy(TimetableWeek::week), total)
    }

    private fun JsonObject.string(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull

    private fun JsonObject.strictInt(key: String): Int? =
        (this[key] as? JsonPrimitive)?.takeUnless { it.isString }?.integralInt()

    private fun invalid(): Nothing = fail(PocketError.INVALID_INPUT)

    private const val MAX_BYTES = 16 * 1024 * 1024
}

class ImportedTimetable internal constructor(
    val term: TimetableTerm,
    val weeks: List<TimetableWeek>,
    val courseCount: Int,
)
