// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

/** Parsing status only; identity ownership must be checked by the caller. */
enum class JwxtExamStatus { SUCCESS, EMPTY, AUTH_REQUIRED, IDENTITY_MISSING, PROTOCOL_ERROR, CLOSED_SOURCE }
data class JwxtOption(val value: String, val label: String, val selected: Boolean = false)
data class JwxtExamArrangement(
    val campus: String, val examCampus: String, val sessionName: String, val courseCode: String,
    val courseName: String, val teacher: String, val examTime: String, val room: String,
    val seatNo: String, val ticketNo: String, val remark: String,
)
class JwxtIdentityResult internal constructor(val status: JwxtExamStatus, val studentId: String?)
class JwxtExamOptionsResult internal constructor(val status: JwxtExamStatus, val terms: List<JwxtOption>, val categories: List<JwxtOption>)
class JwxtExamResult internal constructor(val status: JwxtExamStatus, val items: List<JwxtExamArrangement>)

data class JwxtInClassExam(
    val term: String, val courseCode: String, val courseName: String, val examWeek: String,
    val weekday: String, val section: String, val invigilator: String, val room: String,
    val examTime: String, val examType: String, val remark: String,
)

data class JwxtLevelExam(
    val examCourse: String, val numericScore: String, val gradeScore: String, val startTime: String,
    val endTime: String, val auditStatus: String, val writtenScore: String, val machineScore: String,
    val totalScore: String, val nonNumericScore: String,
)

data class JwxtDeferredExam(
    val term: String, val courseName: String, val hours: String, val credits: String,
    val examMethod: String, val scoreMark: String, val reason: String, val auditStatus: String,
    val applyTime: String,
)

class JwxtExamTable<T : Any> internal constructor(val status: JwxtExamStatus, val items: List<T>)

enum class JwxtMakeupStatus { OUTSIDE_REGISTRATION_PERIOD, REGISTRATION_PAGE_AVAILABLE }
