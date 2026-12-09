package com.upcpocket.shared.grades

import kotlinx.coroutines.Job

class GradesLogin internal constructor() {
    internal val lifetime = Job()

    fun cancelRequests() = lifetime.cancel()

    val loginUrl: String get() = ""

    fun isLandingPage(url: String): Boolean = false

    fun allowsNavigation(url: String): Boolean = false
}

class GradesWebCookie(internal val name: String, internal val value: String, internal val domain: String, internal val path: String, internal val expiresAtEpochMillis: Long) {
    override fun toString() = "GradesWebCookie([redacted])"
}
