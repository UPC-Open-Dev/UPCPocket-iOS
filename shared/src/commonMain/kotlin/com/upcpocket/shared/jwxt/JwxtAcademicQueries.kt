// Read-only endpoint and form contracts from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.JwxtRead
import io.ktor.http.Parameters
import io.ktor.http.parameters

internal class JwxtVerifiedReader(
    private val read: suspend (JwxtRead, Parameters, Parameters?) -> String,
) {
    suspend fun get(endpoint: JwxtRead, query: Parameters = Parameters.Empty): String = read(endpoint, query, null)
    suspend fun post(endpoint: JwxtRead, fields: Parameters): String = read(endpoint, Parameters.Empty, fields)
}

internal class JwxtAcademicRead(
    val page: JwxtAcademicPage,
    val gradeDetails: Map<JwxtAcademicRow, Parameters>? = null,
)

internal suspend fun JwxtVerifiedReader.academicRead(
    kind: JwxtAcademicPageKind,
    knownOptions: JwxtAcademicOptions?,
    term: String?,
    secondary: String?,
    page: Int,
): JwxtAcademicRead {
    val notices = kind in setOf(JwxtAcademicPageKind.ANNOUNCEMENTS, JwxtAcademicPageKind.MESSAGES, JwxtAcademicPageKind.LEAVES)
    if (page != 1 && !notices) fail(PocketError.INVALID_INPUT)
    if (secondary != null && kind !in setOf(JwxtAcademicPageKind.GRADES, JwxtAcademicPageKind.TIMETABLE)) {
        fail(PocketError.INVALID_INPUT)
    }
    return when (kind) {
        JwxtAcademicPageKind.GRADES -> {
            val options = knownOptions ?: JwxtAcademicProtocol.gradeOptions(get(JwxtRead.GRADE_OPTIONS))
            val selectedTerm = select(options.terms, term, options.defaultTerm)
            val mode = select(options.secondary, secondary, options.defaultSecondary)
            val html = post(JwxtRead.GRADE_LIST, form(
                "kksj" to selectedTerm, "kcxz" to "", "kcsx" to "", "kcmc" to "", "xsfs" to mode,
                "sfxsbcxq1" to "1", "sfxsbcxq" to "", "mold" to "",
            ))
            val (page, details) = JwxtAcademicProtocol.grades(html)
            JwxtAcademicRead(page.withFilters(options, selectedTerm, mode), details)
        }
        JwxtAcademicPageKind.EXECUTION_PLAN -> {
            val html = get(JwxtRead.PLAN_EXECUTION)
            JwxtAcademicRead(JwxtAcademicProtocol.courseTable(html, kind))
        }
        JwxtAcademicPageKind.COMPLETION -> {
            val (major, fields) = JwxtAcademicProtocol.completionForm(get(JwxtRead.PLAN_COMPLETION_INDEX))
            JwxtAcademicRead(JwxtAcademicProtocol.completion(post(JwxtRead.PLAN_COMPLETION, fields), major))
        }
        JwxtAcademicPageKind.TIMETABLE, JwxtAcademicPageKind.CALENDAR -> {
            val timetable = kind == JwxtAcademicPageKind.TIMETABLE
            val endpoint = if (timetable) JwxtRead.TIMETABLE else JwxtRead.CALENDAR
            val html = if (term == null && secondary == null) {
                get(endpoint)
            } else {
                val options = knownOptions ?: fail(PocketError.INVALID_INPUT)
                val selectedTerm = select(options.terms, term, options.defaultTerm)
                val form = if (timetable) {
                    val week = select(options.secondary, secondary, options.defaultSecondary)
                    form("cj0701id" to "", "zc" to week, "demo" to "", "xnxq01id" to selectedTerm,
                        "sfFD" to "1", "wkbkc" to "", "kbjcmsid" to "")
                } else {
                    if (secondary != null) fail(PocketError.INVALID_INPUT)
                    form("xnxq01id" to selectedTerm, "xqt" to selectedTerm)
                }
                post(endpoint, form)
            }
            val page = if (timetable) JwxtAcademicProtocol.timetable(html) else JwxtAcademicProtocol.calendar(html)
            val options = checkNotNull(page.options)
            val filters = JwxtAcademicOptions(
                options.terms.ifEmpty { knownOptions?.terms.orEmpty() },
                options.secondary.ifEmpty { knownOptions?.secondary.orEmpty() },
            )
            val activeTerm = options.terms.firstOrNull { it.selected }?.value ?: term ?: filters.defaultTerm
            val activeSecond = options.secondary.firstOrNull { it.selected }?.value ?: secondary ?: filters.defaultSecondary
            JwxtAcademicRead(page.withFilters(filters, activeTerm, activeSecond))
        }
        JwxtAcademicPageKind.SELECTIONS, JwxtAcademicPageKind.PRE_SELECTIONS, JwxtAcademicPageKind.TEACHING_PROGRESS -> {
            val (optionsEndpoint, listEndpoint) = when (kind) {
                JwxtAcademicPageKind.SELECTIONS -> JwxtRead.SELECTION_OPTIONS to JwxtRead.SELECTION_LIST
                JwxtAcademicPageKind.PRE_SELECTIONS -> JwxtRead.PRE_SELECTION_OPTIONS to JwxtRead.PRE_SELECTION_LIST
                else -> JwxtRead.TEACHING_OPTIONS to JwxtRead.TEACHING_LIST
            }
            val options = knownOptions ?: JwxtAcademicProtocol.selectionOptions(get(optionsEndpoint))
            val selected = select(options.terms, term, options.defaultTerm)
            val filters = if (kind == JwxtAcademicPageKind.TEACHING_PROGRESS) {
                form("xnxqid" to selected, "kkyx" to "", "kcmc" to "", "skjs" to "")
            } else form("xnxqid" to selected)
            val page = JwxtAcademicProtocol.courseTable(post(listEndpoint, filters), kind)
            JwxtAcademicRead(page.withFilters(options, selected, null))
        }
        JwxtAcademicPageKind.PROFILE -> fail(PocketError.INVALID_INPUT)
        JwxtAcademicPageKind.GRADUATION, JwxtAcademicPageKind.WARNINGS, JwxtAcademicPageKind.STATUS_CHANGES -> {
            val endpoint = when (kind) {
                JwxtAcademicPageKind.GRADUATION -> JwxtRead.GRADUATION
                JwxtAcademicPageKind.WARNINGS -> JwxtRead.WARNINGS
                else -> JwxtRead.STATUS_CHANGES
            }
            JwxtAcademicRead(JwxtAcademicProtocol.profileRecords(get(endpoint), kind))
        }
        JwxtAcademicPageKind.ANNOUNCEMENTS, JwxtAcademicPageKind.MESSAGES, JwxtAcademicPageKind.LEAVES -> {
            if (page !in 1..1000) fail(PocketError.INVALID_INPUT)
            val endpoint = when (kind) {
                JwxtAcademicPageKind.ANNOUNCEMENTS -> JwxtRead.ANNOUNCEMENTS
                JwxtAcademicPageKind.MESSAGES -> JwxtRead.MESSAGES
                else -> JwxtRead.LEAVES
            }
            val html = if (page == 1) get(endpoint) else post(endpoint, form("pageIndex" to page.toString()))
            JwxtAcademicRead(JwxtAcademicProtocol.notices(html, kind, page))
        }
    }
}

private fun select(choices: List<JwxtOption>, requested: String?, default: String?): String {
    val value = requested ?: default ?: fail(PocketError.INVALID_INPUT)
    if (value.length > 256 || choices.count { it.value == value } != 1) fail(PocketError.INVALID_INPUT)
    return value
}

private fun form(vararg pairs: Pair<String, String>) = parameters {
    pairs.forEach { (key, value) -> append(key, value) }
}

private fun JwxtAcademicPage.withFilters(options: JwxtAcademicOptions, term: String?, secondary: String?) =
    JwxtAcademicPage(groups, summary, options, term, secondary)
