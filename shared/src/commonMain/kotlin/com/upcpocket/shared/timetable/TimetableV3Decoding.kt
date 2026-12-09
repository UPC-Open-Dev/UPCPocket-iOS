package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.datetime.LocalDate
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

internal fun protocolError(): Nothing = fail(PocketError.PROTOCOL)

internal fun JsonObject.requiredArray(name: String): JsonArray = this[name] as? JsonArray ?: protocolError()

internal fun JsonObject.requiredText(name: String): String = this[name].text() ?: protocolError()

internal fun JsonElement?.text(): String? {
    val primitive = this as? JsonPrimitive ?: return null
    if (!primitive.isString && primitive.booleanOrNull != null) return null
    return primitive.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
}

internal fun JsonElement?.integralInt(): Int? {
    val number = text()?.toDoubleOrNull() ?: return null
    if (!number.isFinite() || number % 1 != 0.0 || number !in Int.MIN_VALUE.toDouble()..Int.MAX_VALUE.toDouble()) {
        return null
    }
    return number.toInt()
}

private val parseTimetableDatePattern = Regex("([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})")

internal fun parseTimetableDate(raw: String): LocalDate? {
    val parts = parseTimetableDatePattern.matchEntire(raw)?.groupValues ?: return null
    return try {
        LocalDate(parts[1].toInt(), parts[2].toInt(), parts[3].toInt())
    } catch (_: IllegalArgumentException) {
        null
    }
}
