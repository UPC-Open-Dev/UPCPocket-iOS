package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.APP_HOST
import com.upcpocket.shared.network.CAS_HOST
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.TIMETABLE_CALLBACK
import com.upcpocket.shared.network.TIMETABLE_LOGIN_URL
import com.upcpocket.shared.network.TIMETABLE_PAGE
import com.upcpocket.shared.network.isTimetableLanding
import com.upcpocket.shared.network.isTimetableLoginNavigation
import com.upcpocket.shared.network.parseLoginUrl
import io.ktor.http.parseServerSetCookieHeader
import kotlinx.coroutines.Job

/** An attempt belongs to the repository that created it. */
class TimetableLogin internal constructor() {
    val loginUrl: String get() = TIMETABLE_LOGIN_URL
    // Owned by TimetableRepository's state lock, and carried into the resulting session.
    internal var authorization: TimetableAuthorization? = null

    fun allowsNavigation(url: String): Boolean = parseLoginUrl(url)?.isTimetableLoginNavigation() == true

    fun isLandingPage(url: String): Boolean = parseLoginUrl(url)?.isTimetableLanding() == true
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

internal class TimetableCookies private constructor(
    private val scope: CookieScope,
    private val cookies: List<TimetableWebCookie>,
) {
    fun headerFor(path: String, now: Long): String =
        optionalHeader(path, now) ?: fail(PocketError.AUTH_REQUIRED)

    fun optionalHeader(path: String, now: Long): String? {
        val header = cookies.filter { it.expiresAtEpochMillis > now && path.matchesCookiePath(it.path) }
            .sortedByDescending { it.path.length }
            .joinToString("; ") { "${it.name}=${it.value}" }
        return header.takeIf { it.isNotEmpty() && it.length <= MAX_COOKIE_HEADER }
    }

    fun applyResponse(setCookies: List<String>, path: String, now: Long): TimetableCookies {
        val updated = cookies.filter { it.expiresAtEpochMillis > now }
            .associateByTo(linkedMapOf()) { it.name to it.path }
        for (header in setCookies) {
            if (header.length > MAX_SET_COOKIE) continue
            val parsed = runCatching { parseServerSetCookieHeader(header) }.getOrNull() ?: continue
            val effectivePath = parsed.path?.takeIf { it.startsWith('/') }
                ?: path.substringBeforeLast('/').ifEmpty { "/" }
            val expires = when (val age = parsed.maxAge) {
                null -> parsed.expires?.timestamp ?: Long.MAX_VALUE
                else -> now + age.toLong() * 1000
            }
            val cookie = TimetableWebCookie(parsed.name, parsed.value, parsed.domain ?: scope.host, effectivePath, expires)
            if (!cookie.isAllowed(scope)) continue
            val key = cookie.name to cookie.path
            if (expires <= now) {
                updated.remove(key)
            } else {
                updated[key] = cookie
            }
        }
        return TimetableCookies(scope, updated.values.toList())
    }

    fun businessCookies(now: Long): TimetableCookies = fromWeb(cookies, now)

    private enum class CookieScope(val host: String, val paths: List<String>) {
        CAS(CAS_HOST, listOf("/cas/login")),
        CALLBACK(APP_HOST, listOf(TIMETABLE_CALLBACK, TIMETABLE_PAGE, SchoolEndpoint.TIMETABLE_INDEX.path,
            SchoolEndpoint.TIMETABLE_WEEK.path)),
        BUSINESS(APP_HOST, listOf(SchoolEndpoint.TIMETABLE_INDEX.path, SchoolEndpoint.TIMETABLE_WEEK.path)),
    }

    companion object {
        private const val MAX_SET_COOKIE = 8192
        private const val MAX_COOKIE_HEADER = 16384
        private val cookieName = Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}")
        private val cookieValue = Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{0,4096}")

        fun forCas() = TimetableCookies(CookieScope.CAS, emptyList())
        fun forCallback() = TimetableCookies(CookieScope.CALLBACK, emptyList())

        fun fromWeb(cookies: List<TimetableWebCookie>, now: Long): TimetableCookies = TimetableCookies(
            CookieScope.BUSINESS,
            cookies.filter { it.isAllowed(CookieScope.BUSINESS) && it.expiresAtEpochMillis > now }
                .distinctBy { it.name to it.path },
        )

        private fun TimetableWebCookie.isAllowed(scope: CookieScope): Boolean =
            domain.removePrefix(".").equals(scope.host, true) &&
                cookieName.matches(name) && cookieValue.matches(value) &&
                scope.paths.any { it.matchesCookiePath(path) }

        private fun String.matchesCookiePath(cookiePath: String): Boolean = cookiePath.startsWith('/') &&
            (this == cookiePath || startsWith(if (cookiePath.endsWith('/')) cookiePath else "$cookiePath/"))
    }
}
