package com.upcpocket.shared.timetable

class TimetableLogin internal constructor() {
    val loginUrl: String get() = ""

    fun allowsNavigation(url: String): Boolean = false

    fun isLandingPage(url: String): Boolean = false
}
