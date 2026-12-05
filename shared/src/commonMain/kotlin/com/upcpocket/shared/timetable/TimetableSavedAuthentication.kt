package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.casFormStatuses
import com.upcpocket.shared.network.isTimetableCallbackDestination
import com.upcpocket.shared.network.isTimetableCasCallback
import com.upcpocket.shared.network.isTimetableCasLogin
import com.upcpocket.shared.network.isTimetableLoginNavigation
import com.upcpocket.shared.network.parseLoginUrl
import com.upcpocket.shared.network.resolveTimetableAuthUrl
import io.ktor.http.parameters

internal suspend fun SchoolHttp.authenticateTimetable(
    login: TimetableLogin,
    username: String,
    password: String,
    now: () -> Long,
    checkAttempt: suspend () -> Unit,
    startRequest: suspend (suspend () -> com.upcpocket.shared.network.TimetableLoginResponse) -> com.upcpocket.shared.network.TimetableLoginResponse,
    parseForm: suspend (String, io.ktor.http.Url) -> TimetablePasswordForm? = { body, url -> parseTimetablePasswordForm(body, url) },
    verifyAssets: suspend (List<String>, suspend (String) -> String) -> Boolean = { paths, fetch ->
        verifyTimetableCasAssets(paths, fetch)
    },
): TimetableCookies {
    if (username.isBlank() || username.length > 254 || password.isEmpty() || password.length > 1024 ||
        username.any { it.isFormControl() } || password.any { it.isFormControl() }
    ) fail(PocketError.INVALID_INPUT)

    val entry = parseLoginUrl(login.loginUrl)?.takeIf { it.isTimetableCasLogin() }
        ?: fail(PocketError.PROTOCOL)
    checkAttempt()
    val page = startRequest { requestTimetableLogin(entry, cookie = null) }
    checkAttempt()
    if (page.status in 300..399 || page.status == 401 || page.status == 403) fail(PocketError.AUTH_REQUIRED)
    if (page.status != 200) fail(PocketError.UPSTREAM)
    val form = parseForm(page.body, entry) ?: fail(PocketError.AUTH_REQUIRED)
    if (form.assetPaths.isNotEmpty()) {
        checkAttempt()
        startRequest {
            if (!verifyAssets(form.assetPaths, ::requestTimetableAsset)) fail(PocketError.AUTH_REQUIRED)
            page
        }
        checkAttempt()
    }
    val casCookies = TimetableCookies.forCas().applyResponse(page.setCookies, entry.encodedPath, now())

    val fields = parameters {
        append("username", username)
        append("password", password)
        append("type", "username_password")
        append("execution", form.execution)
        append("_eventId", "submit")
        append("submit", form.submit)
    }
    checkAttempt()
    val submitted = startRequest { requestTimetableLogin(
        form.action, casCookies.optionalHeader(form.action.encodedPath, now()), fields, formPage = entry,
    ) }
    checkAttempt()
    if (submitted.status in casFormStatuses || submitted.status in setOf(307, 308)) {
        fail(PocketError.AUTH_REQUIRED)
    }
    if (submitted.status !in setOf(301, 302, 303)) fail(PocketError.UPSTREAM)

    var callback = submitted.location?.let { resolveTimetableAuthUrl(form.action, it) } ?: fail(PocketError.PROTOCOL)
    if (!callback.isTimetableCasCallback()) {
        fail(if (callback.isTimetableLoginNavigation()) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL)
    }

    // Keep the CAS and timetable cookie jars separate. Every hop after the password form is a GET.
    var appCookies = TimetableCookies.forCallback()
    repeat(8) {
        checkAttempt()
        val response = startRequest { requestTimetableLogin(callback, appCookies.optionalHeader(callback.encodedPath, now())) }
        checkAttempt()
        appCookies = appCookies.applyResponse(response.setCookies, callback.encodedPath, now())
        when (response.status) {
            200 -> return appCookies.businessCookies(now())
            401, 403 -> fail(PocketError.AUTH_REQUIRED)
            301, 302, 303, 307, 308 -> {
                val next = response.location?.let { resolveTimetableAuthUrl(callback, it) } ?: fail(PocketError.PROTOCOL)
                if (!next.isTimetableCallbackDestination()) {
                    fail(if (next.isTimetableLoginNavigation()) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL)
                }
                callback = next
            }
            else -> fail(PocketError.UPSTREAM)
        }
    }
    fail(PocketError.PROTOCOL)
}

private fun Char.isFormControl(): Boolean = this <= '\u001f' || this == '\u007f'
