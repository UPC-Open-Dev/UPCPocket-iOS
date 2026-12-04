package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

internal fun bad(): Nothing = fail(PocketError.PROTOCOL)

private fun JsonObject.text(key: String, required: Boolean = false): String? {
    val value = this[key] ?: if (required) bad() else return null
    if (value is JsonNull) return null
    val primitive = value as? JsonPrimitive ?: bad()
    if (!primitive.isString && primitive.content.toDoubleOrNull() == null) bad()
    return primitive.content
}

private fun marker(value: String?): String = value?.takeIf {
    it.isNotBlank() && it.length <= 64 && it.none { char -> char == '|' || char.isISOControl() }
} ?: bad()

private fun root(document: JsonObject): JsonObject {
    val code = document.text("e", true)?.toIntOrNull() ?: bad()
    if (code == 10013) fail(PocketError.AUTH_REQUIRED)
    if (code != 0) fail(PocketError.UPSTREAM)
    return document["d"] as? JsonObject ?: bad()
}

internal fun index(document: JsonObject): GradesIndex {
    val data = root(document)
    val entries = data["terms"] as? JsonArray ?: bad()
    if (entries.size !in 1..200) bad()
    val terms = entries.map { entry ->
        val item = entry as? JsonObject ?: bad()
        GradesTerm(marker(item.text("year", true)), marker(item.text("term", true)))
    }
    if (terms.map { it.year to it.term }.distinct().size != terms.size) bad()
    val params = data["params"]
    if (params != null && params !is JsonNull && params !is JsonObject) bad()
    val parameters = params as? JsonObject
    val year = parameters?.text("year")
    val term = parameters?.text("xq")
    val current = if (year != null && term != null) {
        marker(year)
        marker(term)
        terms.firstOrNull { it.year == year && it.term == term } ?: bad()
    } else null
    return GradesIndex(terms, current)
}

internal fun courses(document: JsonObject, term: GradesTerm): List<GradesCourse> {
    val entries = root(document)["list"] as? JsonArray ?: bad()
    if (entries.size > 5000) bad()
    return entries.mapIndexed { ordinal, entry ->
        val item = entry as? JsonObject ?: bad()
        val name = item.text("kcmc", true)?.takeIf { it.isNotBlank() } ?: bad()
        val scoreText = item.text("kccj", true)
        val nature = item.text("kclx", true)?.trim()?.takeIf { it.isNotEmpty() }
        val creditsText = item.text("xf")
        val examType = item.text("exame_type")
        val credits = creditsText?.toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 }
        val reason = when {
            examType?.contains("重修") == true || examType?.contains("补考") == true -> "重修或补考待核"
            score(scoreText) == null -> "成绩待核"
            credits == null || credits <= 0 -> "学分待核"
            else -> null
        }
        GradesCourse(term, ordinal, name, scoreText, if (credits == null) null else creditsText,
            nature, examType, band(score(scoreText)), reason)
    }
}
