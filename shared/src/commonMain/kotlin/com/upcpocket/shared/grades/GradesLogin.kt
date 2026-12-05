package com.upcpocket.shared.grades

import com.upcpocket.shared.network.APP_HOST
import com.upcpocket.shared.network.APP_ORIGIN
import com.upcpocket.shared.network.CAS_HOST
import com.upcpocket.shared.network.parseLoginUrl
import io.ktor.http.parameters
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import com.upcpocket.shared.timetable.TimetableAuthorization

internal const val PAGE = "/site/score/index"
internal const val INDEX = "/score/wap/default/get-index"
internal const val DATA = "/score/wap/default/get-data"
internal enum class GradesEndpoint(val path: String) {
    INDEX("/score/wap/default/get-index"),
    DATA("/score/wap/default/get-data"),
}
internal const val CALLBACK = "/a_upc/api/cas/login"
internal const val SERVICE = "$APP_ORIGIN$CALLBACK?redirect=$APP_ORIGIN$PAGE"
internal const val LOGIN = "https://$CAS_HOST/cas/login?service=$APP_ORIGIN$CALLBACK?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fscore%2Findex&from=wap&noAutoRedirect=1"

class GradesLogin internal constructor() {
    internal val lifetime = Job()
    private val authorization = MutableStateFlow<TimetableAuthorization?>(null)
    internal fun bindAuthorization(gate: TimetableAuthorization) { authorization.value = gate }
    fun cancelRequests() {
        val gate = authorization.value
        if (gate == null) { lifetime.cancel(); return }
        try { gate.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
    val loginUrl: String get() = LOGIN
    fun isLandingPage(url: String): Boolean = parseLoginUrl(url)?.let { it.host.equals(APP_HOST, true) && it.encodedPath == PAGE && it.parameters.isEmpty() && it.fragment.isEmpty() } == true
    fun allowsNavigation(url: String): Boolean = parseLoginUrl(url)?.let { u ->
        if (u.fragment.isNotEmpty()) false else when (u.host.lowercase()) {
            CAS_HOST -> u.encodedPath.startsWith("/cas/") && (u.parameters.getAll("service") == null || u.parameters.getAll("service") == listOf(SERVICE))
            APP_HOST -> when (u.encodedPath) {
                PAGE -> u.parameters.isEmpty()
                CALLBACK -> u.parameters.names().all { it in setOf("ticket", "redirect", "from") } && u.parameters.getAll("ticket")?.size == 1 && !u.parameters["ticket"].isNullOrBlank() && u.parameters.getAll("redirect") == listOf("$APP_ORIGIN$PAGE") && (u.parameters.getAll("from") == null || u.parameters.getAll("from") == listOf("wap"))
                else -> false
            }
            else -> false
        }
    } == true
}
class GradesWebCookie(internal val name: String, internal val value: String, internal val domain: String, internal val path: String, internal val expiresAtEpochMillis: Long) {
    override fun toString() = "GradesWebCookie([redacted])"
}
