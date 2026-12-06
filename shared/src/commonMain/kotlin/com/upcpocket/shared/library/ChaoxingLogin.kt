package com.upcpocket.shared.library

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.CAS_HOST
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.parseLoginUrl
import com.upcpocket.shared.network.splitCombinedSetCookie
import com.upcpocket.shared.network.submitSavedCas
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.Url
import io.ktor.http.parseServerSetCookieHeader
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Clock

private const val TYRZFW_HOST = "tyrzfw.chaoxing.com"
private const val PASSPORT2_API_HOST = "passport2-api.chaoxing.com"
private const val OFFICE_HOST = "office.chaoxing.com"
private const val I_CHAOXING_HOST = "i.chaoxing.com"
private const val CHAOXING_COOKIE_DOMAIN = "chaoxing.com"

private const val FID_ENC = "e32f8fbde51f9dba"
private const val MAPP_ID = "4197453"
private const val SEAT_ENTRY = "https://$OFFICE_HOST/front/third/apps/seat/index?fidEnc=$FID_ENC&mappId=$MAPP_ID"
private const val TYRZFW_INIT_PATH = "/auth3/upc/cas/init"
private const val TYRZFW_CALLBACK_PATH = "/auth3/upc/cas/index"
private const val PASSPORT2_CASRECEIVE_PATH = "/api/v2/casreceive"
private const val OFFICE_SEAT_PATH = "/front/third/apps/seat/index"
private const val OFFICE_LEGACY_SEAT_PATH = "/front/apps/seat/index"
private const val MAX_REDIRECT_HOPS = 8

/**
 * Single-use Chaoxing office session cookie header bound to one login attempt and account token.
 */
class ChaoxingSessionToken internal constructor(
    value: String,
    private val login: ChaoxingLogin,
    private val authorization: TimetableAuthorization,
) {
    private val pending = MutableStateFlow<String?>(value)
    private val lifetime = Job()

    init {
        authorization.bind(lifetime)
        val registration = login.lifetime.invokeOnCompletion { lifetime.cancel() }
        lifetime.invokeOnCompletion { pending.value = null; registration.dispose() }
    }

    /** Takes the cookie header once, only while the attempt and owning account remain authorized. */
    fun takeIfCurrent(): String? {
        var result: String? = null
        var consumed = false
        var discard = false
        try {
            authorization.run {
                if (login.lifetime.isActive && lifetime.isActive) {
                    val current = pending.value
                    if (current != null && pending.compareAndSet(current, null)) {
                        consumed = true
                        result = current
                    }
                }
            }
        } catch (_: Exception) {
            result = null
            val remaining = pending.value
            discard = remaining != null && pending.compareAndSet(remaining, null)
        }
        if (!lifetime.isActive || !login.lifetime.isActive) result = null
        if (consumed || discard) lifetime.cancel()
        return result
    }

    override fun toString(): String = "ChaoxingSessionToken([redacted])"
}

class ChaoxingLogin internal constructor() {
    internal val lifetime = Job()
    private val authorization = MutableStateFlow<TimetableAuthorization?>(null)
    internal fun bindAuthorization(value: TimetableAuthorization) { authorization.value = value }
    fun cancelRequests() {
        val gate = authorization.value
        if (gate == null) { lifetime.cancel(); return }
        try { gate.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
}

class ChaoxingLoginRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    private val lock = Mutex()
    private var active: Attempt? = null

    private class Attempt(val login: ChaoxingLogin) {
        var authorization: TimetableAuthorization? = null
        var used = false
        var busy = false
    }

    private fun now() = clock.now().toEpochMilliseconds()

    private fun check(login: ChaoxingLogin): Attempt {
        val attempt = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        attempt.authorization?.run {}
        return attempt
    }

    suspend fun beginLogin(): ChaoxingLogin = lock.withLock {
        active?.login?.cancelRequests()
        ChaoxingLogin().also { active = Attempt(it) }
    }

    suspend fun end(login: ChaoxingLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active = null } }
    }

    private suspend fun <T> request(login: ChaoxingLogin, action: suspend () -> T): T = coroutineScope {
        val task = async(start = CoroutineStart.LAZY) { action() }
        val registration = login.lifetime.invokeOnCompletion { task.cancel() }
        try {
            lock.withLock {
                val attempt = check(login)
                val start = { attempt.authorization?.bind(task); task.start(); Unit }
                if (attempt.authorization == null) start() else attempt.authorization!!.run(start)
            }
            task.await()
        } catch (cancelled: CancellationException) {
            currentCoroutineContext().ensureActive()
            lock.withLock { check(login) }
            throw cancelled
        } finally { registration.dispose(); task.cancel() }
    }

    suspend fun completeSavedLogin(
        login: ChaoxingLogin,
        username: String,
        password: String,
        authorization: TimetableAuthorization,
    ): PocketResult<ChaoxingSessionToken> = pocketResult {
        if (username.isBlank() || username.length > 254 || password.isEmpty() || password.length > 1024 ||
            username.any { it <= '\u001f' || it == '\u007f' } || password.any { it <= '\u001f' || it == '\u007f' }
        ) fail(PocketError.INVALID_INPUT)
        val attempt = lock.withLock {
            val current = check(login)
            if (current.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (current.used) fail(PocketError.SUPERSEDED)
            authorization.run {
                if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                login.bindAuthorization(authorization)
                current.authorization = authorization
            }
            current.busy = true
            current.used = true
            current
        }
        try {
            val cookieHeader = authenticate(login, username, password)
            lock.withLock {
                check(login)
                var delivered: ChaoxingSessionToken? = null
                authorization.run {
                    if (active !== attempt || !login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                    delivered = ChaoxingSessionToken(cookieHeader, login, authorization)
                }
                delivered ?: fail(PocketError.SUPERSEDED)
            }
        } catch (failure: PocketFailure) {
            lock.withLock { check(login) }
            throw failure
        } finally {
            withContext(NonCancellable) { lock.withLock { attempt.busy = false } }
        }
    }

    private suspend fun authenticate(login: ChaoxingLogin, username: String, password: String): String {
        val service = CasService.CHAOXING
        val entry = parseLoginUrl(SEAT_ENTRY) ?: fail(PocketError.PROTOCOL)
        val jar = ChaoxingCookieJar()

        suspend fun hop(url: Url): com.upcpocket.shared.network.TimetableLoginResponse {
            lock.withLock { check(login) }
            val response = request(login) { http.requestChaoxingHop(url, jar.headerFor(url, now())) }
            lock.withLock { check(login) }
            jar.applyResponse(url, response.setCookies, now())
            return response
        }

        val entryRes = hop(entry)
        if (entryRes.status !in 300..399) failForStatus(entryRes.status)
        val initUrl = entryRes.location?.let { resolveChaoxingUrl(entry, it) }
            ?.takeIf(::isAllowedTyrzfwInit) ?: fail(PocketError.PROTOCOL)
        val initPage = hop(initUrl)
        if (initPage.status != 200) failForStatus(initPage.status)

        val casUrl = extractJsLocation(initPage.body)
            ?.let { resolveChaoxingUrl(initUrl, it) }
            ?.takeIf { service.isLogin(it) } ?: fail(PocketError.PROTOCOL)

        val callback = http.submitSavedCas(
            service,
            casUrl,
            username,
            password,
            ::now,
            { lock.withLock { check(login) } },
            { action -> request(login, action) },
        )

        var callbackPage = hop(callback)
        if (callbackPage.status in 300..399) {
            val next = callbackPage.location?.let { resolveChaoxingUrl(callback, it) }
                ?.takeIf { isAllowedTyrzfwCallback(it, requireTicket = false) }
                ?: fail(PocketError.PROTOCOL)
            callbackPage = hop(next)
        }
        if (callbackPage.status != 200) failForStatus(callbackPage.status)

        val passportUrl = extractJsLocation(callbackPage.body)
            ?.let { resolveChaoxingUrl(callback, it) }
            ?.takeIf(::isAllowedPassport2Casreceive) ?: fail(PocketError.PROTOCOL)

        var receive = hop(passportUrl)
        if (receive.status in 300..399) {
            val next = receive.location?.let { resolveChaoxingUrl(passportUrl, it) }
                ?.takeIf(::isAllowedIChaoxing) ?: fail(PocketError.PROTOCOL)
            receive = hop(next)
        }
        if (receive.status != 200) failForStatus(receive.status)

        val officeUrl = extractHiddenInput(receive.body, "refer")
            ?.let(::decodeHtmlEntities)
            ?.let { parseLoginUrl(it) }
            ?.takeIf(::isAllowedOfficeSeatEntry) ?: fail(PocketError.PROTOCOL)

        var currentOffice = officeUrl
        var office = hop(currentOffice)
        var hops = 0
        while (office.status in 300..399 && hops++ < MAX_REDIRECT_HOPS) {
            val next = office.location?.let { resolveChaoxingUrl(currentOffice, it) }
                ?.takeIf(::isAllowedOfficeSeatEntry) ?: fail(PocketError.PROTOCOL)
            currentOffice = next
            office = hop(next)
        }
        if (office.status != 200) failForStatus(office.status)
        if (!office.body.contains("userLoginInfo")) fail(PocketError.PROTOCOL)

        val cookie = jar.headerFor(entry, now()) ?: fail(PocketError.PROTOCOL)
        if (!isPlausibleCookieHeader(cookie)) fail(PocketError.PROTOCOL)
        return cookie
    }

    private fun failForStatus(status: Int): Nothing = when {
        status in setOf(401, 403, 429) -> fail(PocketError.AUTH_REQUIRED)
        status >= 500 -> fail(PocketError.UPSTREAM)
        else -> fail(PocketError.PROTOCOL)
    }
}

private class ChaoxingCookieJar {
    private data class Entry(
        val name: String,
        val value: String,
        val domain: String,
        val hostOnly: Boolean,
        val path: String,
        val expiresAt: Long,
    )

    private val entries = mutableListOf<Entry>()

    fun applyResponse(url: Url, headers: List<String>, now: Long) {
        val requestHost = url.host.lowercase()
        val requestPath = url.encodedPath
        entries.removeAll { it.expiresAt <= now }
        for (raw in headers.flatMap(::splitCombinedSetCookie)) {
            val parsed = runCatching { parseServerSetCookieHeader(raw) }.getOrNull() ?: continue
            val rawDomain = parsed.domain?.removePrefix(".")?.lowercase()
            val domain = rawDomain ?: requestHost
            val hostOnly = rawDomain == null
            if (domain !in ALLOWED_COOKIE_DOMAINS) continue
            if (domain != requestHost && (hostOnly || !requestHost.endsWith(".$domain"))) continue
            val path = parsed.path?.takeIf { it.startsWith('/') }
                ?: requestPath.substringBeforeLast('/').ifEmpty { "/" }
            if (!COOKIE_NAME.matches(parsed.name) || !isAllowedCookieValue(parsed.value)) continue
            val expiry = parsed.maxAge?.let { now + it.toLong() * 1000 }
                ?: parsed.expires?.timestamp
                ?: Long.MAX_VALUE
            entries.removeAll { it.name == parsed.name && it.domain == domain && it.path == path }
            if (expiry > now && entries.size < 64) {
                entries += Entry(parsed.name, parsed.value, domain, hostOnly, path, expiry)
            }
        }
    }

    fun headerFor(url: Url, now: Long): String? {
        val targetHost = url.host.lowercase()
        val targetPath = url.encodedPath.ifEmpty { "/" }
        entries.removeAll { it.expiresAt <= now }
        return entries
            .filter { entry ->
                val hostMatch = if (entry.hostOnly) {
                    entry.domain == targetHost
                } else {
                    entry.domain == targetHost || targetHost.endsWith(".${entry.domain}")
                }
                hostMatch && matchesCookiePath(targetPath, entry.path)
            }
            .sortedByDescending { it.path.length }
            .joinToString("; ") { "${it.name}=${it.value}" }
            .takeIf { it.isNotEmpty() && it.length <= 8192 }
    }

    private companion object {
        val ALLOWED_COOKIE_DOMAINS = setOf(
            CAS_HOST,
            TYRZFW_HOST,
            PASSPORT2_API_HOST,
            OFFICE_HOST,
            I_CHAOXING_HOST,
            CHAOXING_COOKIE_DOMAIN,
        )
        val COOKIE_NAME = Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}")
        fun isAllowedCookieValue(value: String): Boolean =
            value.length <= 4096 && value.none { it < ' ' || it == '\u007f' || it == ';' }
    }
}

private fun matchesCookiePath(path: String, cookiePath: String): Boolean =
    cookiePath.startsWith('/') && (path == cookiePath || path.startsWith(if (cookiePath.endsWith('/')) cookiePath else "$cookiePath/"))

internal fun isAllowedChaoxingHopUrl(url: Url): Boolean {
    if (!isAllowedHttpsHost(url, url.host)) return false
    return when (url.host.lowercase()) {
        OFFICE_HOST -> isAllowedOfficeSeatEntry(url)
        TYRZFW_HOST -> isAllowedTyrzfwInit(url) || isAllowedTyrzfwCallback(url, requireTicket = true) || isAllowedTyrzfwCallback(url, requireTicket = false)
        PASSPORT2_API_HOST -> isAllowedPassport2Casreceive(url)
        I_CHAOXING_HOST -> isAllowedIChaoxing(url)
        else -> false
    }
}

private fun isAllowedHttpsHost(url: Url, host: String): Boolean =
    parseLoginUrl(url.toString()) != null && url.host.equals(host, ignoreCase = true) && url.fragment.isEmpty()

private fun isAllowedTyrzfwInit(url: Url): Boolean {
    if (!isAllowedHttpsHost(url, TYRZFW_HOST) || url.encodedPath != TYRZFW_INIT_PATH) return false
    val p = url.parameters
    if (p.names().any { it !in setOf("refer", "mappId") || p.getAll(it)?.size != 1 }) return false
    val refer = p["refer"] ?: return false
    if (!isAllowedSeatRefer(refer)) return false
    val mappId = p["mappId"]
    return mappId == null || mappId == MAPP_ID
}

private fun isAllowedTyrzfwCallback(url: Url, requireTicket: Boolean): Boolean {
    if (!isAllowedHttpsHost(url, TYRZFW_HOST) || url.encodedPath != TYRZFW_CALLBACK_PATH) return false
    val p = url.parameters
    if (requireTicket) {
        if (p.names() != setOf("ticket") || p.getAll("ticket")?.size != 1) return false
        val ticket = p["ticket"] ?: return false
        return ticket.startsWith("ST-") && ticket.length in 8..4096 && ticket.all { it in '!'..'~' }
    }
    return p.isEmpty()
}

private fun isAllowedPassport2Casreceive(url: Url): Boolean {
    if (!isAllowedHttpsHost(url, PASSPORT2_API_HOST) || url.encodedPath != PASSPORT2_CASRECEIVE_PATH) return false
    val allowedNames = setOf("thirdinfo", "refer", "setmain", "time", "signature", "appid", "casfrom", "casinfo", "casenc")
    val p = url.parameters
    if (p.isEmpty() || p.names().any { it !in allowedNames || p.getAll(it)?.size != 1 }) return false
    if (p["thirdinfo"].isNullOrBlank()) return false
    if (p["refer"]?.let(::isAllowedSeatRefer) != true) return false
    if (p["setmain"] != "true") return false
    val casfrom = p["casfrom"]
    return casfrom == null || casfrom == "login"
}

private fun isAllowedIChaoxing(url: Url): Boolean {
    if (!isAllowedHttpsHost(url, I_CHAOXING_HOST)) return false
    return url.encodedPath in setOf("", "/", "/base", "/base/")
}

private fun isAllowedOfficeSeatEntry(url: Url): Boolean {
    if (!isAllowedHttpsHost(url, OFFICE_HOST)) return false
    if (url.encodedPath !in setOf(OFFICE_SEAT_PATH, OFFICE_LEGACY_SEAT_PATH)) return false
    val p = url.parameters
    if (p.names() != setOf("fidEnc", "mappId") || p.names().any { p.getAll(it)?.size != 1 }) return false
    return p["fidEnc"] == FID_ENC && p["mappId"] == MAPP_ID
}

private fun isAllowedSeatRefer(raw: String): Boolean {
    val url = parseLoginUrl(raw) ?: return false
    if (url.fragment.isNotEmpty() || !url.host.equals(OFFICE_HOST, ignoreCase = true)) return false
    if (url.encodedPath !in setOf(OFFICE_SEAT_PATH, OFFICE_LEGACY_SEAT_PATH)) return false
    val p = url.parameters
    if (p["fidEnc"] != FID_ENC) return false
    return p.names().all { it in setOf("fidEnc", "mappId", "seatId") }
}

private fun resolveChaoxingUrl(base: Url, raw: String): Url? {
    if (raw.startsWith("//") || '#' in raw || raw.any { it <= ' ' || it == '\\' || it == '\u007f' }) return null
    val origin = "https://${base.host}"
    val absolute = when {
        raw.startsWith("https://", ignoreCase = true) -> raw
        raw.startsWith("http://", ignoreCase = true) -> return null
        raw.startsWith('/') -> origin + raw
        raw.startsWith('?') -> origin + base.encodedPath + raw
        ':' !in raw -> origin + base.encodedPath.substringBeforeLast('/') + "/" + raw
        else -> return null
    }
    return parseLoginUrl(absolute)
}

private fun extractJsLocation(html: String): String? {
    val match = JS_LOCATION.find(html) ?: return null
    return decodeJsString(match.groupValues[1])
}

private fun extractHiddenInput(html: String, id: String): String? {
    val tag = HIDDEN_INPUT.findAll(html).firstOrNull { match ->
        ATTRIBUTE_ID.find(match.value)?.groupValues?.get(1) == id
    }?.value ?: return null
    return ATTRIBUTE_VALUE.find(tag)?.groupValues?.get(1)
}

private fun decodeJsString(value: String): String {
    var out = value.replace("\\/", "/")
    out = UNICODE_ESCAPE.replace(out) { match ->
        match.groupValues[1].toInt(16).toChar().toString()
    }
    out = HEX_ESCAPE.replace(out) { match ->
        match.groupValues[1].toInt(16).toChar().toString()
    }
    return out.replace("\\\"", "\"").replace("\\\\", "\\")
}

private fun decodeHtmlEntities(value: String): String = value
    .replace("&amp;", "&")
    .replace("&quot;", "\"")
    .replace("&#39;", "'")
    .replace("&lt;", "<")
    .replace("&gt;", ">")

private fun isPlausibleCookieHeader(value: String): Boolean =
    value.isNotBlank() &&
        value.length <= 8 * 1024 &&
        value.contains('=') &&
        !value.contains('\r') &&
        !value.contains('\n')

private val JS_LOCATION = Regex("""window\.location(?:\.href)?\s*=\s*["']([^"']+)["']""", RegexOption.IGNORE_CASE)
private val HIDDEN_INPUT = Regex("<input\\b[^>]*>", RegexOption.IGNORE_CASE)
private val ATTRIBUTE_ID = Regex("""\bid\s*=\s*["']([^"']+)["']""", RegexOption.IGNORE_CASE)
private val ATTRIBUTE_VALUE = Regex("""\bvalue\s*=\s*["']([^"']*)["']""", RegexOption.IGNORE_CASE)
private val UNICODE_ESCAPE = Regex("""\\u([0-9a-fA-F]{4})""")
private val HEX_ESCAPE = Regex("""\\x([0-9a-fA-F]{2})""")
