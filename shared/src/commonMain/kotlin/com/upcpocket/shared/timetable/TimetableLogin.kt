package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.coroutines.Job

class TimetableLogin internal constructor() {
    val loginUrl: String get() = ""

    fun allowsNavigation(url: String): Boolean = false

    fun isLandingPage(url: String): Boolean = false
}

/** Runs a synchronous action only while its owner still authorizes this session. */
class TimetableAuthorization(private val withAuthorization: (action: () -> Unit) -> Boolean) {
    private val lifetime = Job()

    /** Cancel outstanding requests when the owning account authorization is invalidated. */
    fun revoke() { lifetime.cancel() }

    internal fun bind(request: Job) {
        val registration = lifetime.invokeOnCompletion { request.cancel() }
        request.invokeOnCompletion { registration.dispose() }
    }

    internal fun run(action: () -> Unit) {
        var outcome: Result<Unit>? = null
        val allowed = withAuthorization { outcome = runCatching {
            if (!lifetime.isActive) fail(PocketError.SUPERSEDED)
            action()
        } }
        outcome?.getOrThrow()
        if (!allowed || outcome == null) fail(PocketError.SUPERSEDED)
    }
}

/** A cookie from the isolated school web session. Use Long.MAX_VALUE for a session cookie. */
class TimetableWebCookie(
    internal val name: String,
    internal val value: String,
    internal val domain: String,
    internal val path: String,
    internal val expiresAtEpochMillis: Long,
) {
    override fun toString(): String = "TimetableWebCookie([redacted])"
}
