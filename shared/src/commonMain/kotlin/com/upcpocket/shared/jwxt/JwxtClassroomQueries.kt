// Read-only classroom schedule contracts from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.JwxtRead
import io.ktor.http.parameters
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

class JwxtClassroomOptions internal constructor(
    val terms: List<JwxtOption>,
    val periodModes: List<JwxtOption>,
    val campuses: List<JwxtOption>,
    val buildings: List<JwxtOption>,
    val term: String,
    val periodMode: String,
    val campus: String,
    val building: String,
    val maxSections: Int,
)

class JwxtClassroomSelection(
    val building: String,
    val weekStart: Int,
    val weekEnd: Int,
    val weekdayStart: Int,
    val weekdayEnd: Int,
    val sectionStart: Int,
    val sectionEnd: Int,
)

internal suspend fun JwxtVerifiedReader.classroomOptions(
    previous: JwxtClassroomOptions?,
    campus: String?,
    term: String?,
    mode: String?,
): JwxtClassroomOptions {
    val base = previous ?: parseClassroomOptions(get(JwxtRead.CLASSROOM_OPTIONS))
    val targetTerm = choice(base.terms, term ?: base.term)
    val targetMode = choice(base.periodModes, mode ?: base.periodMode)
    val targetCampus = choice(base.campuses, campus ?: base.campus)
    val buildings = if (targetCampus != base.campus || previous == null && base.buildings.isEmpty()) {
        val response = post(JwxtRead.CLASSROOM_BUILDINGS, parameters { append("xqid", targetCampus) })
        val array = parseJson(response) as? JsonArray ?: fail(PocketError.PROTOCOL)
        array.mapNotNull { element ->
            val record = element as? JsonObject ?: fail(PocketError.PROTOCOL)
            val id = (record["dm"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val name = (record["dmmc"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            id.takeIf { it.isNotBlank() }?.let { JwxtOption(it, name.ifBlank { id }) }
        }.distinctBy { it.value }
    } else base.buildings
    val building = buildings.firstOrNull { it.value == base.building }?.value ?: buildings.firstOrNull()?.value.orEmpty()
    val sections = if (targetMode.isNotEmpty() && (previous == null || targetMode != base.periodMode || targetTerm != base.term)) {
        try {
            val result = get(JwxtRead.CLASSROOM_PERIODS, parameters {
                append("xnxq", targetTerm)
                append("kbjcmsid", targetMode)
            })
            val obj = parseJson(result) as? JsonObject ?: fail(PocketError.PROTOCOL)
            if ((obj["success"] as? JsonPrimitive)?.booleanOrNull == false) fail(PocketError.UPSTREAM)
            (obj["mtdjs"] as? JsonPrimitive)?.intOrNull?.coerceIn(1, 20) ?: fail(PocketError.PROTOCOL)
        } catch (error: PocketFailure) {
            if (error.error !in setOf(PocketError.PROTOCOL, PocketError.UPSTREAM)) throw error
            base.maxSections
        }
    } else base.maxSections
    return JwxtClassroomOptions(
        base.terms, base.periodModes, base.campuses, buildings,
        targetTerm, targetMode, targetCampus, building, sections,
    )
}

private fun parseClassroomOptions(html: String): JwxtClassroomOptions {
    JwxtAcademicProtocol.requirePage(html)
    val terms = JwxtHtmlLite.extractSelectOptions(html, "xnxqh").filter { it.value.isNotBlank() }
    val modes = JwxtHtmlLite.extractSelectOptions(html, "kbjcmsid").ifEmpty { listOf(JwxtOption("", "默认节次")) }
    val campuses = JwxtHtmlLite.extractSelectOptions(html, "xqid").filter { it.value.isNotBlank() }
    val buildings = JwxtHtmlLite.extractSelectOptions(html, "jzwid").filter { it.value.isNotBlank() }
    if (terms.isEmpty() || campuses.isEmpty()) fail(PocketError.PROTOCOL)
    fun default(items: List<JwxtOption>) = (items.firstOrNull { it.selected } ?: items.firstOrNull())?.value.orEmpty()
    return JwxtClassroomOptions(terms, modes, campuses, buildings, default(terms), default(modes),
        default(campuses), default(buildings), 12)
}

internal suspend fun JwxtVerifiedReader.classroomGrid(
    options: JwxtClassroomOptions, input: JwxtClassroomSelection,
): JwxtAcademicPage {
    val building = if (input.building.isEmpty()) "" else choice(options.buildings, input.building)
    checkRange(input.weekStart, input.weekEnd, 30)
    checkRange(input.weekdayStart, input.weekdayEnd, 7)
    checkRange(input.sectionStart, input.sectionEnd, options.maxSections)
    val form = parameters {
        append("xnxqh", options.term)
        append("kbjcmsid", options.periodMode)
        append("xqid", options.campus)
        append("jzwid", building)
        for (name in listOf("skyx", "jxlvalue", "skjsid", "skjs", "jsid")) append(name, "")
        for ((name, value) in listOf(
            "zc1" to input.weekStart, "zc2" to input.weekEnd, "skxq1" to input.weekdayStart,
            "skxq2" to input.weekdayEnd, "jc1" to input.sectionStart, "jc2" to input.sectionEnd,
        )) {
            append(name, if (value == 0) "" else value.toString())
        }
    }
    return JwxtAcademicProtocol.classroomGrid(post(JwxtRead.CLASSROOM_GRID, form))
}

private fun parseJson(response: String) =
    runCatching { Json.parseToJsonElement(response) }.getOrNull() ?: run {
        JwxtAcademicProtocol.requirePage(response)
        fail(PocketError.PROTOCOL)
    }

private fun choice(items: List<JwxtOption>, value: String): String {
    if (value.length > 256 || items.count { it.value == value } != 1) fail(PocketError.INVALID_INPUT)
    return value
}

private fun checkRange(first: Int, last: Int, upper: Int) {
    if (first !in 0..upper || last !in 0..upper || (last != 0 && first > last)) fail(PocketError.INVALID_INPUT)
}
