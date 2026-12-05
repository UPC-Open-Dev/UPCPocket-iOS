// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

/** Parsing status only; identity ownership must be checked by the caller. */
enum class JwxtExamStatus { SUCCESS, EMPTY, AUTH_REQUIRED, IDENTITY_MISSING, PROTOCOL_ERROR }
data class JwxtOption(val value: String, val label: String, val selected: Boolean = false)
data class JwxtExamArrangement(
    val campus: String, val examCampus: String, val sessionName: String, val courseCode: String,
    val courseName: String, val teacher: String, val examTime: String, val room: String,
    val seatNo: String, val ticketNo: String, val remark: String,
)
class JwxtIdentityResult internal constructor(val status: JwxtExamStatus, val studentId: String?)
class JwxtExamOptionsResult internal constructor(val status: JwxtExamStatus, val terms: List<JwxtOption>, val categories: List<JwxtOption>)
class JwxtExamResult internal constructor(val status: JwxtExamStatus, val items: List<JwxtExamArrangement>)
