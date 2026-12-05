package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.network.parseLoginUrl
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.authenticateSavedCas
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import io.ktor.client.HttpClient
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpHeaders
import io.ktor.http.parseServerSetCookieHeader
import io.ktor.utils.io.readRemaining
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.readByteArray
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlin.time.Clock

private const val HOST = "service.upc.edu.cn"
private const val ORIGIN = "https://$HOST"
private const val LANDING = "$ORIGIN/v2/site/index"
private const val CALLBACK = "/site/login/cas-login"
private const val SERVICE = "$ORIGIN$CALLBACK?redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fv2%2Fsite%2Findex"
private const val LOGIN = "https://cas.upc.edu.cn/cas/login?" +
    "service=https%3A%2F%2Fservice.upc.edu.cn%2Fsite%2Flogin%2Fcas-login%3F" +
    "redirect_url%3Dhttps%253A%252F%252Fservice.upc.edu.cn%252Fv2%252Fsite%252Findex" +
    "&from=wap&noAutoRedirect=1"
private enum class Endpoint(val path: String) { PROBE("/site/message/count"), PENDING("/site/my-task/todo"), APPLICATIONS("/site/process/inst-list") }

class EStationPersonalLogin internal constructor() {
    private val lifetime = Job()
    fun cancelRequests() { lifetime.cancel() }
    internal fun bind(job: Job) {
        val registration = lifetime.invokeOnCompletion { job.cancel() }
        job.invokeOnCompletion { registration.dispose() }
    }
    internal fun checkActive() { if (!lifetime.isActive) fail(PocketError.SUPERSEDED) }
    val loginUrl: String get() = LOGIN
    fun isLandingPage(url: String): Boolean = parseLoginUrl(url)?.let {
        it.host.equals(HOST, true) && it.encodedPath == "/v2/site/index" && it.parameters.isEmpty() && it.fragment.isEmpty()
    } == true
    fun allowsNavigation(url: String): Boolean = parseLoginUrl(url)?.let { u ->
        if (u.fragment.isNotEmpty()) false else when (u.host.lowercase()) {
            "cas.upc.edu.cn" -> u.encodedPath.startsWith("/cas/") &&
                (u.parameters.getAll("service") == null || u.parameters.getAll("service") == listOf(SERVICE))
            HOST -> when (u.encodedPath) {
                "/v2/site/index" -> u.parameters.isEmpty()
                CALLBACK -> u.parameters.names().all { it == "ticket" || it == "redirect_url" } &&
                    u.parameters.getAll("ticket")?.size == 1 && !u.parameters["ticket"].isNullOrBlank() &&
                    u.parameters.getAll("redirect_url") == listOf(LANDING)
                else -> false
            }
            else -> false
        }
    } == true
}
class EStationWebCookie(
    internal val name: String,
    internal val value: String,
    internal val domain: String,
    internal val path: String,
    internal val expiresAtEpochMillis: Long,
) {
    // WebKit's existing public cookie bridge does not provide these attributes.
    internal var secure: Boolean? = null
    internal var httpOnly: Boolean? = null
    internal var hostOnly: Boolean? = null
    override fun toString(): String = "EStationWebCookie([redacted])"
}
enum class EStationPersonalSection { PENDING, APPLICATIONS }
class EStationPersonalItem internal constructor(
    val rowKey: Int,
    val title: String,
    val status: String?,
    val currentNode: String?,
    val createdAt: String?,
    val thirdParty: Boolean,
    val progressPercent: Int?,
    val nodeCount: Int?,
)
class EStationPersonalPage internal constructor(
    val items: List<EStationPersonalItem>,
    val total: Int,
    val page: Int,
    val pageSize: Int,
    val hasMore: Boolean,
    val pageInRange: Boolean,
    val completeForPage: Boolean,
)

private fun matches(path: String, cookiePath: String): Boolean = cookiePath.startsWith('/') &&
    (path == cookiePath || path.startsWith(if (cookiePath.endsWith('/')) cookiePath else "$cookiePath/"))
private fun valid(c: EStationWebCookie): Boolean = c.domain.removePrefix(".").equals(HOST, true) &&
    Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}").matches(c.name) &&
    Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{1,4096}").matches(c.value) &&
    Endpoint.entries.any { matches(it.path, c.path) }
private class Cookies(private val entries: List<EStationWebCookie>) {
    fun retainedFrom(sent: Cookies, path: String, now: Long): Boolean = entries.any { current ->
        current.expiresAtEpochMillis > now && matches(path, current.path) &&
            listOf(Endpoint.PENDING.path, Endpoint.APPLICATIONS.path).any { matches(it, current.path) } && sent.entries.any {
            it.name == current.name && it.value == current.value && it.path == current.path &&
                it.domain.removePrefix(".").equals(current.domain.removePrefix("."), true) && it.expiresAtEpochMillis > now &&
                (it.secure == null || it.secure == current.secure) &&
                (it.httpOnly == null || it.httpOnly == current.httpOnly) &&
                (it.hostOnly == null || it.hostOnly == current.hostOnly)
        }
    }
    fun header(path: String, now: Long): String = entries.filter { it.expiresAtEpochMillis > now && matches(path, it.path) }
        .sortedByDescending { it.path.length }.joinToString("; ") { "${it.name}=${it.value}" }
        .takeIf { it.isNotEmpty() && it.length <= 16384 } ?: fail(PocketError.AUTH_REQUIRED)
    fun apply(headers: List<String>, requestPath: String, now: Long): Cookies {
        val updated = entries.filter { it.expiresAtEpochMillis > now }.associateByTo(linkedMapOf()) { it.name to it.path }
        for (raw in headers) {
            if (raw.length > 8192) continue
            val parsed = try {
                parseServerSetCookieHeader(raw)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // An invalid optional cookie must not discard the authenticated response.
                continue
            }
            val path = parsed.path ?: requestPath.substringBeforeLast('/').ifEmpty { "/" }
            val age = parsed.maxAge
            val expiry = if (age != null) {
                if (age <= 0) 0L else if (age.toLong() > (Long.MAX_VALUE - now) / 1000) Long.MAX_VALUE else now + age.toLong() * 1000
            } else parsed.expires?.timestamp ?: Long.MAX_VALUE
            val cookie = EStationWebCookie(parsed.name, parsed.value, parsed.domain ?: HOST, path, expiry).apply {
                secure = parsed.secure; httpOnly = parsed.httpOnly; hostOnly = parsed.domain == null
            }
            if (expiry <= now || parsed.value.isEmpty()) {
                if (cookie.domain.removePrefix(".").equals(HOST, true) && path.startsWith('/')) updated.remove(cookie.name to path)
            } else if (valid(cookie)) updated[cookie.name to path] = cookie
        }
        return Cookies(updated.values.toList())
    }
    companion object { fun fromWeb(cookies: List<EStationWebCookie>, now: Long) = Cookies(cookies.filter { valid(it) && it.expiresAtEpochMillis > now }.distinctBy { it.name to it.path }) }
}
private data class Response(val body: JsonObject, val cookies: List<String>)

class EStationPersonalRepository internal constructor(private val client: HttpClient, private val clock: Clock) {
    private class Attempt(val login: EStationPersonalLogin) {
        var busy = false
        var started = false
        var cookies: Cookies? = null
        var authorization: TimetableAuthorization? = null
        var passwordTried = false
        var activeRequest: Job? = null
    }
    private val lock = Mutex()
    private var active: Attempt? = null
    internal var beforeCommit: suspend () -> Unit = {}
    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: EStationPersonalLogin): Attempt {
        login.checkActive()
        val attempt = active?.takeIf { it.login === login } ?: fail(PocketError.SUPERSEDED)
        attempt.authorization?.run { }
        return attempt
    }
    private fun <T> commit(login: EStationPersonalLogin, attempt: Attempt, action: () -> T): T {
        check(login)
        var result: T? = null
        val execute = {
            login.checkActive()
            result = action()
            try { login.checkActive() } catch (failure: PocketFailure) {
                attempt.cookies = null
                throw failure
            }
        }
        if (attempt.authorization == null) execute() else attempt.authorization!!.run(execute)
        @Suppress("UNCHECKED_CAST")
        return result as T
    }
    suspend fun beginLogin(): EStationPersonalLogin = lock.withLock {
        active?.login?.cancelRequests()
        active?.cookies = null
        EStationPersonalLogin().also { active = Attempt(it) }
    }
    suspend fun end(login: EStationPersonalLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active?.cookies = null; active = null } }
    }
    suspend fun completeLogin(login: EStationPersonalLogin, landingUrl: String, cookies: List<EStationWebCookie>): PocketResult<EStationPersonalLogin> =
        completeWeb(login, landingUrl, cookies, null)

    suspend fun completeAuthorizedLogin(login: EStationPersonalLogin, landingUrl: String, cookies: List<EStationWebCookie>, authorization: TimetableAuthorization): PocketResult<EStationPersonalLogin> =
        completeWeb(login, landingUrl, cookies, authorization)

    private suspend fun completeWeb(login: EStationPersonalLogin, landingUrl: String, cookies: List<EStationWebCookie>, authorization: TimetableAuthorization?): PocketResult<EStationPersonalLogin> = pocketResult {
        val attempt = lock.withLock {
            val a = check(login)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (a.started) fail(PocketError.SUPERSEDED)
            if (a.authorization != null && a.authorization !== authorization) fail(PocketError.SUPERSEDED)
            if (authorization != null) { authorization.run { }; a.authorization = authorization }
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            a.busy = true
            a.started = true
            a
        }
        try {
            val scoped = Cookies.fromWeb(cookies, now())
            val response = authorizedRequest(login) { request(Endpoint.PROBE, scoped, null) }
            val code = response.body["e"] as? JsonPrimitive ?: fail(PocketError.PROTOCOL)
            if (code.isString || code.content != "0") {
                if (code.content in listOf("10042", "100421", "30000")) fail(PocketError.AUTH_REQUIRED)
                fail(PocketError.PROTOCOL)
            }
            if (response.body["d"] !is JsonObject) fail(PocketError.PROTOCOL)
            val updated = scoped.apply(response.cookies, Endpoint.PROBE.path, now())
            updated.header(Endpoint.PROBE.path, now())
            if (!updated.retainedFrom(scoped, Endpoint.PROBE.path, now())) fail(PocketError.AUTH_REQUIRED)
            beforeCommit()
            lock.withLock { commit(login, attempt) { attempt.cookies = updated; login } }
        } catch (failure: PocketFailure) {
            lock.withLock { check(login); attempt.cookies = null }
            throw failure
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }
    suspend fun completeSavedLogin(login: EStationPersonalLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<EStationPersonalLogin> = pocketResult {
        val attempt = lock.withLock {
            val a = check(login)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (a.started || a.passwordTried || (a.authorization != null && a.authorization !== authorization)) fail(PocketError.SUPERSEDED)
            authorization.run { }; a.authorization = authorization; a.passwordTried = true; a.busy = true
            a
        }
        try {
            val cas = SchoolHttp(client).authenticateSavedCas(CasService.ESTATION_PERSONAL, username, password, ::now,
                { lock.withLock { check(login) } }, { action -> authorizedRequest(login, action) })
            val scoped = Cookies.fromWeb(cas.values.map { source ->
                EStationWebCookie(source.name, source.value, source.domain, source.path, source.expiresAt).apply {
                    secure = source.secure; httpOnly = source.httpOnly; hostOnly = source.hostOnly
                }
            }, now())
            val response = authorizedRequest(login) { request(Endpoint.PROBE, scoped, null) }
            val code = response.body["e"] as? JsonPrimitive ?: fail(PocketError.PROTOCOL)
            if (code.isString || code.content != "0") {
                if (code.content in listOf("10042", "100421", "30000")) fail(PocketError.AUTH_REQUIRED)
                fail(PocketError.PROTOCOL)
            }
            if (response.body["d"] !is JsonObject) fail(PocketError.PROTOCOL)
            val updated = scoped.apply(response.cookies, Endpoint.PROBE.path, now())
            updated.header(Endpoint.PROBE.path, now())
            if (!updated.retainedFrom(scoped, Endpoint.PROBE.path, now())) fail(PocketError.AUTH_REQUIRED)
            beforeCommit()
            lock.withLock { commit(login, attempt) { attempt.started = true; attempt.cookies = updated; login } }
        } catch (failure: PocketFailure) {
            lock.withLock { check(login) }
            throw failure
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }

    private suspend fun <T> authorizedRequest(login: EStationPersonalLogin, action: suspend () -> T): T = coroutineScope {
        val job = async(start = CoroutineStart.LAZY) { action() }
        try {
            lock.withLock {
                val attempt = check(login)
                val launch = { login.bind(job); attempt.authorization?.bind(job); attempt.activeRequest = job; job.start(); Unit }
                if (attempt.authorization == null) launch() else attempt.authorization!!.run(launch)
            }
            job.await()
        } catch (cancelled: CancellationException) {
            currentCoroutineContext().ensureActive()
            lock.withLock { check(login) }
            throw cancelled
        } finally {
            job.cancel()
            withContext(NonCancellable) { lock.withLock { if (active?.activeRequest === job) active?.activeRequest = null } }
        }
    }

    suspend fun loadPage(login: EStationPersonalLogin, section: EStationPersonalSection, page: Int): PocketResult<EStationPersonalPage> = pocketResult {
        if (page !in 1..50) fail(PocketError.INVALID_INPUT)
        val attempt = lock.withLock {
            val a = check(login)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (a.cookies == null) fail(PocketError.AUTH_REQUIRED)
            a.busy = true
            a
        }
        try {
            val cookies = lock.withLock { check(login); attempt.cookies ?: fail(PocketError.AUTH_REQUIRED) }
            val endpoint = if (section == EStationPersonalSection.PENDING) Endpoint.PENDING else Endpoint.APPLICATIONS
            val response = authorizedRequest(login) { request(endpoint, cookies, page) }
            val result = parsePage(response.body, section, page)
            val updated = cookies.apply(response.cookies, endpoint.path, now())
            updated.header(endpoint.path, now())
            beforeCommit()
            lock.withLock { commit(login, attempt) { attempt.cookies = updated; result } }
        } catch (failure: PocketFailure) {
            lock.withLock {
                check(login)
                if (failure.error == PocketError.AUTH_REQUIRED) { attempt.cookies = null; active = null }
            }
            throw failure
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }
    private suspend fun request(endpoint: Endpoint, cookies: Cookies, page: Int?): Response = try {
        val cookie = cookies.header(endpoint.path, now())
        val query = if (page == null) "" else "?p=$page&page_size=20&status=1"
        client.prepareRequest("$ORIGIN${endpoint.path}$query") {
            header(HttpHeaders.Accept, "application/json")
            header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
            header(HttpHeaders.AcceptEncoding, "identity")
            header(HttpHeaders.CacheControl, "no-store")
            header(HttpHeaders.Cookie, cookie)
        }.execute { response ->
            val status = response.status.value
            if (status == 401 || status == 403 || (status in 300..399 && loginRedirect(response.headers[HttpHeaders.Location]))) fail(PocketError.AUTH_REQUIRED)
            if (status != 200) fail(PocketError.UPSTREAM)
            val mime = response.headers[HttpHeaders.ContentType]?.substringBefore(';')?.trim()?.lowercase()
            val token = "[a-z0-9!#$%&'*+.^_`|~-]+"
            if (mime == null || !mime.matches(Regex("$token/$token")) ||
                (endpoint == Endpoint.PROBE && mime != "application/json") ||
                (endpoint != Endpoint.PROBE && !mime.substringAfter('/').contains("json"))
            ) fail(PocketError.PROTOCOL)
            if (response.headers[HttpHeaders.ContentEncoding]?.equals("identity", true) == false) fail(PocketError.PROTOCOL)
            val max = 2L * 1024 * 1024
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > max) fail(PocketError.RESPONSE_TOO_LARGE)
            val bytes = response.bodyAsChannel().readRemaining(max + 1).use { it.readByteArray() }
            if (bytes.size > max) fail(PocketError.RESPONSE_TOO_LARGE)
            val text = try { bytes.decodeToString(throwOnInvalidSequence = true) } catch (_: CharacterCodingException) { fail(PocketError.PROTOCOL) }
            val body = try { Json.parseToJsonElement(text) as? JsonObject ?: fail(PocketError.PROTOCOL) } catch (_: SerializationException) { fail(PocketError.PROTOCOL) }
            Response(body, response.headers.getAll(HttpHeaders.SetCookie).orEmpty())
        }
    } catch (_: HttpRequestTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: ConnectTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: SocketTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: IOException) { fail(PocketError.NETWORK) }
}
private fun loginRedirect(location: String?): Boolean {
    if (location == null) return false
    if (location == CALLBACK || location.startsWith("$CALLBACK?")) return true
    val url = parseLoginUrl(location) ?: return false
    return (url.host.equals(HOST, true) && url.encodedPath == CALLBACK) ||
        (url.host.equals("cas.upc.edu.cn", true) && url.encodedPath == "/cas/login")
}
private fun JsonElement?.integer(): Long? = (this as? JsonPrimitive)?.content?.takeIf { it.matches(Regex("-?(?:0|[1-9][0-9]*)")) }?.toLongOrNull()
private fun JsonElement?.numberInt(): Int? = (this as? JsonPrimitive)
    ?.takeUnless { it.isString }
    ?.integer()
    ?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }
    ?.toInt()

private fun JsonObject.text(key: String, limit: Int): String? {
    val value = this[key] ?: return null
    if (value is JsonNull) return null
    val p = value as? JsonPrimitive ?: fail(PocketError.PROTOCOL)
    if (!p.isString) fail(PocketError.PROTOCOL)
    return safeText(p.content, limit).value.takeIf { it.isNotBlank() }
}
private fun scalar(value: JsonElement?): String? {
    val p = value as? JsonPrimitive ?: return null
    if (p is JsonNull) return null
    val s = if (p.isString) p.content else p.numberInt()?.toString() ?: return null
    return safeText(s, 80).value.takeIf { it.isNotBlank() }
}
private fun parsePage(document: JsonObject, section: EStationPersonalSection, page: Int): EStationPersonalPage {
    val code = document["e"].integer() ?: fail(PocketError.PROTOCOL)
    if (code in listOf(10042L, 100421L, 30000L)) fail(PocketError.AUTH_REQUIRED)
    if (code != 0L) fail(PocketError.UPSTREAM)
    val data = document["d"] as? JsonObject ?: fail(PocketError.PROTOCOL)
    val total = data["total"].integer()?.takeIf { it in 0..Int.MAX_VALUE.toLong() }?.toInt() ?: fail(PocketError.PROTOCOL)
    val rows = data["list"] as? JsonArray ?: fail(PocketError.PROTOCOL)
    val offset = (page - 1) * 20
    val inRange = page <= maxOf(1, ((total.toLong() + 19) / 20).toInt())
    if (rows.size > 20 || (inRange && offset.toLong() + rows.size > total) || (!inRange && rows.isNotEmpty())) fail(PocketError.PROTOCOL)
    val items = rows.mapIndexed { index, entry ->
        val obj = entry as? JsonObject ?: fail(PocketError.PROTOCOL)
        val pending = section == EStationPersonalSection.PENDING
        val title = (if (pending) listOf("task_name", "app_name", "tag_name") else listOf("thirdparty_name", "app_name", "task_name"))
            .firstNotNullOfOrNull { obj.text(it, 200) } ?: "未命名事项"
        val nodes = when (val value = obj["nodes"]) {
            null, JsonNull -> null
            is JsonArray -> value
            else -> if (pending) null else fail(PocketError.PROTOCOL)
        }
        val progress = obj["percent"]
        val percent = if (pending || progress == null || progress is JsonNull) null else {
            progress.numberInt()?.takeIf { it in 0..100 } ?: fail(PocketError.PROTOCOL)
        }
        val thirdParty = when (val value = obj["thirdparty_id"]) {
            null, JsonNull -> false
            is JsonPrimitive -> if (value.isString) value.content.isNotEmpty()
                else value.booleanOrNull ?: (value.numberInt()?.let { it != 0 } ?: false)
            is JsonArray -> value.isNotEmpty()
            is JsonObject -> value.isNotEmpty()
        }
        val status = if (pending) {
            scalar(obj["task_status"]) ?: obj["status"].numberInt()?.toString()
        } else {
            obj.text("inst_status", 80)
        }
        EStationPersonalItem(
            rowKey = offset + index,
            title = title,
            status = status,
            currentNode = if (pending) obj.text("node_name", 80) else null,
            createdAt = obj.text("created", 40) ?: if (pending) obj.text("send_time", 40) else null,
            thirdParty = thirdParty,
            progressPercent = if (!nodes.isNullOrEmpty()) percent else null,
            nodeCount = if (!nodes.isNullOrEmpty() && percent != null) nodes.size else null,
        )
    }
    val expected = if (inRange) minOf(20, (total - offset).coerceAtLeast(0)) else 0
    return EStationPersonalPage(items, total, page, 20, offset.toLong() + rows.size < total, inRange, inRange && rows.size == expected)
}
