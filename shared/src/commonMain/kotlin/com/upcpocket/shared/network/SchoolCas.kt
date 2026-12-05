package com.upcpocket.shared.network

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.timetable.parseTimetablePasswordForm
import com.upcpocket.shared.timetable.verifyTimetableCasAssets
import io.ktor.http.Url
import io.ktor.http.parameters
import io.ktor.http.parseServerSetCookieHeader

/** Fixed services only: callers cannot supply a credential destination. */
internal enum class CasService(val loginUrl: String, val host: String, val callback: String, val landing: String, val paths: List<String>) {
    TIMETABLE(TIMETABLE_LOGIN_URL, APP_HOST, "/a_upc/api/cas/login", "/site/weekschedule/index", listOf("/timetable/wap/default/get-index", "/timetable/wap/default/get-datatmp")),
    GRADES("https://$CAS_HOST/cas/login?service=$APP_ORIGIN/a_upc/api/cas/login?redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fscore%2Findex&from=wap&noAutoRedirect=1", APP_HOST, "/a_upc/api/cas/login", "/site/score/index", listOf("/score/wap/default/get-index", "/score/wap/default/get-data")),
    ESTATION_PERSONAL("https://$CAS_HOST/cas/login?service=https%3A%2F%2Fservice.upc.edu.cn%2Fsite%2Flogin%2Fcas-login%3Fredirect_url%3Dhttps%253A%252F%252Fservice.upc.edu.cn%252Fv2%252Fsite%252Findex&from=wap&noAutoRedirect=1", "service.upc.edu.cn", "/site/login/cas-login", "/v2/site/index", listOf("/site/message/count", "/site/my-task/todo", "/site/process/inst-list")),
    TANGDAOWAN("https://$CAS_HOST/cas/login?service=https%3A%2F%2Flibspace.upc.edu.cn%2Fremote%2Fstatic%2FcasAuth%2FgetServiceByVerifyTicket%2FcasLogin", "libspace.upc.edu.cn", "/remote/static/casAuth/getServiceByVerifyTicket/casLogin", "/libseat/", listOf("/remote/static/sso/login", "/libseat"));

    fun isLogin(url: Url): Boolean {
        if (this == TIMETABLE) return url.isTimetableCasLogin()
        if (parseLoginUrl(url.toString()) == null || url.fragment.isNotEmpty() || !url.host.equals(CAS_HOST, true) || url.encodedPath != "/cas/login") return false
        val p = url.parameters
        val expected = parseLoginUrl(loginUrl)?.parameters?.get("service") ?: return false
        return p.names().all { it in setOf("service", "from", "noAutoRedirect") && p.getAll(it)?.size == 1 } &&
            p["service"] == expected && (p["from"] == null || p["from"] == "wap") && (p["noAutoRedirect"] == null || p["noAutoRedirect"] == "1")
    }

    /** Interactive pages are never fetched by this flow; retain the attempt for WebKit. */
    fun isInteractive(url: Url): Boolean {
        if (parseLoginUrl(url.toString()) == null || url.fragment.isNotEmpty() ||
            !url.host.equals(CAS_HOST, true) || !url.encodedPath.startsWith("/cas/")) return false
        val expected = parseLoginUrl(loginUrl)?.parameters?.get("service") ?: return false
        return url.parameters.getAll("service") == listOf(expected)
    }

    fun isCallback(url: Url): Boolean {
        if (parseLoginUrl(url.toString()) == null || url.fragment.isNotEmpty() || !url.host.equals(host, true) || url.encodedPath != callback) return false
        val p = url.parameters
        if (this == TANGDAOWAN) {
            val ticket = p["ticket"] ?: return false
            return p.names() == setOf("ticket") && p.getAll("ticket")?.size == 1 &&
                ticket.startsWith("ST-") && ticket.length in 8..4096 && ticket.all { it in '!'..'~' }
        }
        val key = if (this == ESTATION_PERSONAL) "redirect_url" else "redirect"
        val allowed = if (this == ESTATION_PERSONAL) setOf("ticket", key) else setOf("ticket", key, "from")
        val ticket = p["ticket"] ?: return false
        return p.names().all { it in allowed && p.getAll(it)?.size == 1 } && ticket.startsWith("ST-") && ticket.length in 8..4096 && ticket.all { it in '!'..'~' } &&
            p[key] == "https://$host$landing" && (p["from"] == null || p["from"] == "wap")
    }

    fun isLanding(url: Url): Boolean = parseLoginUrl(url.toString()) != null && url.fragment.isEmpty() && url.host.equals(host, true) && url.encodedPath == landing && url.parameters.isEmpty()
}

internal data class CasCookie(
    val name: String, val value: String, val domain: String, val path: String, val expiresAt: Long,
    val secure: Boolean = false, val httpOnly: Boolean = false, val hostOnly: Boolean = true,
) {
    override fun toString(): String = "CasCookie([redacted])"
}
internal class CasBusinessCookies internal constructor(private val service: CasService, internal val values: List<CasCookie>) {
    fun optionalHeader(path: String, now: Long): String? = values.filter { it.expiresAt > now && cookiePath(path, it.path) }
        .sortedByDescending { it.path.length }.joinToString("; ") { "${it.name}=${it.value}" }.takeIf { it.isNotEmpty() && it.length <= 16384 }
    fun headerFor(path: String, now: Long): String = optionalHeader(path, now) ?: fail(PocketError.AUTH_REQUIRED)
    fun applyResponse(headers: List<String>, path: String, now: Long): CasBusinessCookies = CasBusinessCookies(service, updateCookies(values, headers, service.host, path, now, listOf(service.callback, service.landing) + service.paths))
}
private fun cookiePath(path: String, cookie: String) = cookie.startsWith('/') && (path == cookie || path.startsWith(if (cookie.endsWith('/')) cookie else "$cookie/"))
private fun updateCookies(old: List<CasCookie>, headers: List<String>, host: String, path: String, now: Long, allowed: List<String>): List<CasCookie> {
    val result = old.filter { it.expiresAt > now }.associateByTo(linkedMapOf()) { it.name to it.path }
    for (header in headers) {
        if (header.length > 8192) continue
        val p = runCatching { parseServerSetCookieHeader(header) }.getOrNull() ?: continue
        val domain = p.domain ?: host
        val cp = p.path?.takeIf { it.startsWith('/') } ?: path.substringBeforeLast('/').ifEmpty { "/" }
        if (!domain.removePrefix(".").equals(host, true) || allowed.none { cookiePath(it, cp) } || !Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}").matches(p.name) || !Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{0,4096}").matches(p.value)) continue
        val expiry = p.maxAge?.let { now + it.toLong() * 1000 } ?: p.expires?.timestamp ?: Long.MAX_VALUE
        val key = p.name to cp
        if (expiry <= now) result.remove(key) else result[key] = CasCookie(p.name, p.value, domain, cp, expiry, p.secure, p.httpOnly, p.domain == null)
    }
    return result.values.toList()
}

internal suspend fun SchoolHttp.submitSavedCas(service: CasService, entry: Url, username: String, password: String, now: () -> Long,
    checkAttempt: suspend () -> Unit, startRequest: suspend (suspend () -> TimetableLoginResponse) -> TimetableLoginResponse): Url {
    if (username.isBlank() || username.length > 254 || password.isEmpty() || password.length > 1024 || (username + password).any { it <= '\u001f' || it == '\u007f' }) fail(PocketError.INVALID_INPUT)
    if (!service.isLogin(entry)) fail(PocketError.PROTOCOL)
    checkAttempt()
    val page = startRequest { requestSavedCas(service, entry, null) }
    checkAttempt()
    if (page.status in 300..399 || page.status == 401 || page.status == 403) fail(PocketError.AUTH_REQUIRED)
    if (page.status != 200) fail(PocketError.UPSTREAM)
    val form = parseTimetablePasswordForm(page.body, entry, service) ?: fail(PocketError.AUTH_REQUIRED)
    if (form.assetPaths.isNotEmpty()) {
        checkAttempt()
        startRequest { if (!verifyTimetableCasAssets(form.assetPaths, ::requestTimetableAsset)) fail(PocketError.AUTH_REQUIRED); page }
        checkAttempt()
    }
    val cas = updateCookies(emptyList(), page.setCookies, CAS_HOST, entry.encodedPath, now(), listOf("/cas/login"))
    val casHeader = cas.filter { it.expiresAt > now() && cookiePath(form.action.encodedPath, it.path) }.joinToString("; ") { "${it.name}=${it.value}" }.takeIf { it.isNotEmpty() && it.length <= 16384 }
    val fields = parameters { append("username", username); append("password", password); append("type", "username_password"); append("execution", form.execution); append("_eventId", "submit"); append("submit", form.submit) }
    checkAttempt()
    val submitted = startRequest { requestSavedCas(service, form.action, casHeader, fields, entry) }
    checkAttempt()
    if (submitted.status in casFormStatuses || submitted.status in setOf(307, 308)) fail(PocketError.AUTH_REQUIRED)
    if (submitted.status !in setOf(301, 302, 303)) fail(PocketError.UPSTREAM)
    val callback = submitted.location?.let { resolveTimetableAuthUrl(form.action, it) } ?: fail(PocketError.PROTOCOL)
    if (!service.isCallback(callback)) fail(if (service.isInteractive(callback)) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL)
    return callback

}

internal suspend fun SchoolHttp.authenticateSavedCas(service: CasService, username: String, password: String, now: () -> Long,
    checkAttempt: suspend () -> Unit, startRequest: suspend (suspend () -> TimetableLoginResponse) -> TimetableLoginResponse): CasBusinessCookies {
    val entry = parseLoginUrl(service.loginUrl)?.takeIf(service::isLogin) ?: fail(PocketError.PROTOCOL)
    var next = submitSavedCas(service, entry, username, password, now, checkAttempt, startRequest)
    var cookies = CasBusinessCookies(service, emptyList())
    val limit = if (service == CasService.ESTATION_PERSONAL) 5 else 8
    val visited = mutableSetOf<String>()
    repeat(limit) {
        if (!visited.add(next.toString())) fail(PocketError.PROTOCOL)
        checkAttempt()
        val response = startRequest { requestSavedCas(service, next, cookies.optionalHeader(next.encodedPath, now())) }
        checkAttempt()
        cookies = cookies.applyResponse(response.setCookies, next.encodedPath, now())
        when (response.status) {
            200 -> return cookies
            401, 403 -> fail(PocketError.AUTH_REQUIRED)
            301, 302, 303, 307, 308 -> {
                val location = response.location?.let { resolveTimetableAuthUrl(next, it) } ?: fail(PocketError.PROTOCOL)
                if (service == CasService.GRADES && location.host.equals(service.host, true) &&
                    location.encodedPath == service.paths.first() && location.parameters.isEmpty() && location.fragment.isEmpty()) return cookies
                if (!service.isLanding(location) && !service.isCallback(location)) {
                    fail(if (service.isInteractive(location)) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL)
                }
                next = location
            }
            else -> fail(PocketError.UPSTREAM)
        }
    }
    fail(PocketError.PROTOCOL)
}
