package com.upcpocket.shared.jwxt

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
