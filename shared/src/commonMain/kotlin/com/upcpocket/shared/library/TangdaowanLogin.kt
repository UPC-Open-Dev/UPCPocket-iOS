package com.upcpocket.shared.library

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.network.CasBusinessCookies
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.parseLoginUrl
import com.upcpocket.shared.network.submitSavedCas
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.Url
import io.ktor.http.parseQueryString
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

private const val ENTRY = "https://libspace.upc.edu.cn/remote/static/sso/login?redirectUrl=https%3A%2F%2Flibspace.upc.edu.cn%2Flibseat%2F%23%2Flogin"

class TangdaowanAppToken internal constructor(
    value: String,
    private val login: TangdaowanLogin,
    private val authorization: TimetableAuthorization,
) {
    private val pending = MutableStateFlow<String?>(value)
    private val lifetime = Job()

    init {
        authorization.bind(lifetime)
        val registration = login.lifetime.invokeOnCompletion { lifetime.cancel() }
        lifetime.invokeOnCompletion { pending.value = null; registration.dispose() }
    }

    /** Takes the token once, only while the same attempt and account remain authorized. */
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
            // If the gate fails, burn an unclaimed value, but never cancel a
            // different thread that has already consumed it.
            result = null
            val remaining = pending.value
            discard = remaining != null && pending.compareAndSet(remaining, null)
        }
        if (!lifetime.isActive || !login.lifetime.isActive) result = null
        if (consumed || discard) lifetime.cancel()
        return result
    }

    override fun toString(): String = "TangdaowanAppToken([redacted])"
}

class TangdaowanLogin internal constructor() {
    internal val lifetime = Job()
    private val authorization = MutableStateFlow<TimetableAuthorization?>(null)
    internal fun bindAuthorization(value: TimetableAuthorization) { authorization.value = value }
    fun cancelRequests() {
        val gate = authorization.value
        if (gate == null) { lifetime.cancel(); return }
        try { gate.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
}

class TangdaowanLoginRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    private val lock = Mutex()
    private var active: Attempt? = null
    private class Attempt(val login: TangdaowanLogin) {
        var authorization: TimetableAuthorization? = null
        var used = false
        var busy = false
    }
    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: TangdaowanLogin): Attempt {
        val attempt = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        attempt.authorization?.run {}
        return attempt
    }
    suspend fun beginLogin(): TangdaowanLogin = lock.withLock {
        active?.login?.cancelRequests()
        TangdaowanLogin().also { active = Attempt(it) }
    }
    suspend fun end(login: TangdaowanLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active = null } }
    }
    private suspend fun <T> request(login: TangdaowanLogin, action: suspend () -> T): T = coroutineScope {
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

    suspend fun completeSavedLogin(login: TangdaowanLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<TangdaowanAppToken> = pocketResult {
        if (username.isBlank() || username.length > 254 || password.isEmpty() || password.length > 1024 ||
            username.any { it <= '\u001f' || it == '\u007f' } || password.any { it <= '\u001f' || it == '\u007f' }) fail(PocketError.INVALID_INPUT)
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
            val result = authenticate(login, username, password)
            lock.withLock {
                check(login)
                var delivered: TangdaowanAppToken? = null
                authorization.run {
                    if (active !== attempt || !login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                    delivered = TangdaowanAppToken(result, login, authorization)
                }
                delivered ?: fail(PocketError.SUPERSEDED)
            }
        } catch (failure: PocketFailure) {
            lock.withLock { check(login) }
            throw failure
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }

    private suspend fun authenticate(login: TangdaowanLogin, username: String, password: String): String {
        val service = CasService.TANGDAOWAN
        val entry = parseLoginUrl(ENTRY) ?: fail(PocketError.PROTOCOL)
        var jar = CasBusinessCookies(service, emptyList())
        val bootstrap = request(login) { http.requestTangdaowanHop(entry, null) }
        lock.withLock { check(login) }
        if (bootstrap.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
        if (bootstrap.status !in setOf(301, 302, 303, 307, 308)) fail(PocketError.PROTOCOL)
        jar = jar.applyResponse(bootstrap.setCookies, entry.encodedPath, now())
        val cas = bootstrap.location?.let { resolve(entry, it) }?.takeIf { service.isLogin(it) } ?: fail(PocketError.PROTOCOL)
        var next = http.submitSavedCas(service, cas, username, password, ::now,
            { lock.withLock { check(login) } }, { action -> request(login, action) })
        val seen = mutableSetOf<String>()
        repeat(8) {
            lock.withLock { check(login) }
            if (!seen.add(next.toString())) fail(PocketError.PROTOCOL)
            val response = request(login) { http.requestTangdaowanHop(next, jar.optionalHeader(next.encodedPath, now())) }
            lock.withLock { check(login) }
            jar = jar.applyResponse(response.setCookies, next.encodedPath, now())
            when (response.status) {
                401, 403, 429 -> fail(PocketError.AUTH_REQUIRED)
                301, 302, 303, 307, 308 -> {
                    val raw = response.location ?: fail(PocketError.PROTOCOL)
                    val target = resolve(next, raw) ?: fail(PocketError.PROTOCOL)
                    val token = approvedToken(target)
                    if (token != null) return token
                    if (target.fragment.isNotEmpty() || !isSeat(target) || !target.parameters.isEmpty()) fail(PocketError.PROTOCOL)
                    next = target
                }
                200 -> fail(PocketError.AUTH_REQUIRED)
                else -> fail(PocketError.UPSTREAM)
            }
        }
        fail(PocketError.PROTOCOL)
    }
}

private fun resolve(base: Url, raw: String): Url? {
    if (raw.startsWith("//") || raw.any { it <= ' ' || it == '\\' || it == '\u007f' }) return null
    val origin = "https://${base.host}"
    val absolute = when {
        raw.startsWith("https://", true) -> raw
        raw.startsWith('/') -> origin + raw
        raw.startsWith('?') -> origin + base.encodedPath + raw
        raw.startsWith('#') -> origin + base.encodedPath + raw
        else -> return null
    }
    return parseLoginUrl(absolute)
}
private fun isSeat(url: Url): Boolean = url.host.equals("libspace.upc.edu.cn", true) &&
    (url.encodedPath == "/libseat" || url.encodedPath.startsWith("/libseat/"))

private fun approvedToken(url: Url): String? {
    if (!isSeat(url)) fail(PocketError.PROTOCOL)
    val fromQuery = url.parameters.getAll("token").orEmpty()
    val fragment = url.fragment
    val fromFragment = if (fragment.isEmpty()) emptyList() else {
        if (url.encodedPath !in setOf("/libseat", "/libseat/") || !fragment.startsWith("/login?")) fail(PocketError.PROTOCOL)
        val fields = parseQueryString(fragment.substringAfter('?'))
        if (fields.names() != setOf("token")) fail(PocketError.PROTOCOL)
        fields.getAll("token").orEmpty()
    }
    val tokens = fromQuery + fromFragment
    if (tokens.isEmpty()) return null
    if (tokens.size != 1 || tokens.single().isEmpty() || tokens.single().length > 4096 || tokens.single().any { it !in '!'..'~' }) fail(PocketError.PROTOCOL)
    return tokens.single()
}
