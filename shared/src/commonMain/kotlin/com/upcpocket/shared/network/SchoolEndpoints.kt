package com.upcpocket.shared.network

import io.ktor.http.URLParserException
import io.ktor.http.URLProtocol
import io.ktor.http.Url

internal const val APP_HOST = "app.upc.edu.cn"
internal const val APP_ORIGIN = "https://$APP_HOST"
internal const val CAS_HOST = "cas.upc.edu.cn"
internal const val TIMETABLE_PAGE = "/site/weekschedule/index"
internal const val TIMETABLE_CALLBACK = "/a_upc/api/cas/login"
private const val TIMETABLE_SERVICE = "$APP_ORIGIN$TIMETABLE_CALLBACK?redirect=$APP_ORIGIN$TIMETABLE_PAGE"
private const val ENCODED_TIMETABLE_SERVICE = "$APP_ORIGIN$TIMETABLE_CALLBACK" +
    "?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fweekschedule%2Findex"
internal const val TIMETABLE_LOGIN_URL =
    "https://$CAS_HOST/cas/login?service=$ENCODED_TIMETABLE_SERVICE&from=wap&noAutoRedirect=1"

internal enum class SchoolEndpoint(val path: String, val requiresSession: Boolean) {
    TIMETABLE_INDEX("/timetable/wap/default/get-index", true),
    TIMETABLE_WEEK("/timetable/wap/default/get-datatmp", true),
    FREE_CLASSROOM("/freeclass/wap/default/search-all", false),
}

internal fun parseLoginUrl(raw: String): Url? {
    if (!raw.startsWith("https://", ignoreCase = true) || raw.length > 8192 ||
        raw.any { it <= ' ' || it == '\\' || it == '\u007f' }
    ) return null
    val url = try {
        Url(raw)
    } catch (_: URLParserException) {
        return null
    } catch (_: IllegalArgumentException) {
        return null
    }
    if (url.protocol != URLProtocol.HTTPS || url.port != 443 || url.user != null || url.password != null) return null
    val path = url.encodedPath
    if ('%' in path || "//" in path || path.split('/').any { it == ".." || it == "." }) return null
    return url
}

internal fun Url.isTimetableLanding(): Boolean = host.equals(APP_HOST, ignoreCase = true) &&
    encodedPath == TIMETABLE_PAGE && parameters["ticket"] == null

internal fun Url.isTimetableLoginNavigation(): Boolean = when (host.lowercase()) {
    CAS_HOST -> encodedPath.startsWith("/cas/") && parameters.getAll("service").orEmpty().all {
        it == TIMETABLE_SERVICE || it == ENCODED_TIMETABLE_SERVICE
    }
    APP_HOST -> when (encodedPath) {
        TIMETABLE_CALLBACK -> parameters.getAll("redirect").orEmpty().all { it == "$APP_ORIGIN$TIMETABLE_PAGE" } &&
            parameters.getAll("from").orEmpty().all { it == "wap" }
        TIMETABLE_PAGE, SchoolEndpoint.TIMETABLE_INDEX.path -> true
        else -> false
    }
    else -> false
}

// Credential-bearing requests have a narrower boundary than interactive WebKit navigation.
internal fun Url.isTimetableCasLogin(): Boolean =
    isSecureTimetableUrl() && host.equals(CAS_HOST, ignoreCase = true) && encodedPath == "/cas/login" &&
        parameters.hasOnlySingleValues(casQuery) &&
        parameters["service"] in setOf(TIMETABLE_SERVICE, ENCODED_TIMETABLE_SERVICE) &&
        parameters["from"].let { it == null || it == "wap" } &&
        parameters["noAutoRedirect"].let { it == null || it == "1" }

internal fun Url.isTimetableCasCallback(): Boolean =
    isSecureTimetableUrl() && host.equals(APP_HOST, ignoreCase = true) && encodedPath == TIMETABLE_CALLBACK &&
        parameters.hasOnlySingleValues(callbackQuery) &&
        parameters["ticket"]?.let { ticket ->
            ticket.startsWith("ST-") && ticket.length in 8..4096 && ticket.all { it in '!'..'~' }
        } == true &&
        parameters["redirect"].let { it == null || it == "$APP_ORIGIN$TIMETABLE_PAGE" } &&
        parameters["from"].let { it == null || it == "wap" }

internal fun Url.isTimetableCallbackDestination(): Boolean =
    isTimetableCasCallback() ||
        (isSecureTimetableUrl() && host.equals(APP_HOST, ignoreCase = true) && parameters.isEmpty() &&
            (encodedPath == TIMETABLE_PAGE || encodedPath == SchoolEndpoint.TIMETABLE_INDEX.path))

internal fun resolveTimetableAuthUrl(base: Url, raw: String): Url? {
    if ('#' in raw || raw.startsWith("//")) return null
    val origin = "https://${base.host}"
    val absolute = when {
        raw.startsWith("https://", ignoreCase = true) -> raw
        raw.startsWith('/') -> origin + raw
        raw.startsWith('?') -> origin + base.encodedPath + raw
        raw == "login" || raw.startsWith("login?") -> origin + base.encodedPath.substringBeforeLast('/') + "/" + raw
        else -> return null
    }
    return parseLoginUrl(absolute)
}

private fun Url.isSecureTimetableUrl(): Boolean =
    protocol == URLProtocol.HTTPS && port == 443 && user == null && password == null && fragment.isEmpty()

private fun io.ktor.http.Parameters.hasOnlySingleValues(allowed: Set<String>): Boolean =
    names().all { it in allowed && getAll(it)?.size == 1 }

private val casQuery = setOf("service", "from", "noAutoRedirect")
private val callbackQuery = setOf("ticket", "redirect", "from")
