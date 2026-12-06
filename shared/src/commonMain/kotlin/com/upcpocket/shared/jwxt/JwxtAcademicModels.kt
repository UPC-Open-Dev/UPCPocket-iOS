package com.upcpocket.shared.jwxt

enum class JwxtAcademicPageKind {
    GRADES, COMPLETION, EXECUTION_PLAN, TIMETABLE, CALENDAR, SELECTIONS, PRE_SELECTIONS, TEACHING_PROGRESS,
    PROFILE, GRADUATION, WARNINGS, STATUS_CHANGES, ANNOUNCEMENTS, MESSAGES, LEAVES,
}

class JwxtAcademicOptions internal constructor(
    val terms: List<JwxtOption>,
    val secondary: List<JwxtOption> = emptyList(),
) {
    val defaultTerm: String? get() = preferred(terms)
    val defaultSecondary: String? get() = preferred(secondary)

    private fun preferred(choices: List<JwxtOption>): String? =
        (choices.firstOrNull { it.selected } ?: choices.firstOrNull())?.value
}

class JwxtAcademicField internal constructor(val title: String, val value: String)

class JwxtAcademicRow internal constructor(
    val title: String,
    val fields: List<JwxtAcademicField>,
    val hasDetail: Boolean = false,
)

class JwxtAcademicGroup internal constructor(val title: String, val rows: List<JwxtAcademicRow>)

class JwxtAcademicPage internal constructor(
    val groups: List<JwxtAcademicGroup>,
    val summary: List<JwxtAcademicField> = emptyList(),
    val options: JwxtAcademicOptions? = null,
    val term: String? = null,
    val secondary: String? = null,
    val pageNumber: Int = 0,
    val hasNextPage: Boolean = false,
)
