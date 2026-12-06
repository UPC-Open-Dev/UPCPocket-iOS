package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.*
import com.upcpocket.shared.network.*
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*
import kotlin.time.Clock

class CardHistoryRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    private val lock = Mutex()
    private var active: Attempt? = null
    private class Attempt(val login: CardHistoryLogin) {
        var authorization: TimetableAuthorization? = null
        var username: String? = null
        var used = false
        var busy = false
        var officialPending = false
        var consumed = false
    }
    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: CardHistoryLogin): Attempt {
        val current = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        current.authorization?.run { }
        return current
    }
    suspend fun beginLogin(): CardHistoryLogin = lock.withLock {
        active?.login?.cancelRequests()
        CardHistoryLogin().also { active = Attempt(it) }
    }
    suspend fun end(login: CardHistoryLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active = null } }
    }
    private suspend fun <T> request(login: CardHistoryLogin, action: suspend () -> T): T = coroutineScope {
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
    suspend fun loadFirstPage(login: CardHistoryLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<CardHistoryPage> = pocketResult {
        if (username.isBlank() || username.length > 254 || password.isEmpty() || password.length > 1024 || (username + password).any { it <= '\u001f' || it == '\u007f' }) fail(PocketError.INVALID_INPUT)
        val attempt = lock.withLock {
            val a = check(login)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (a.used) fail(PocketError.SUPERSEDED)
            authorization.run { login.bindAuthorization(authorization); a.authorization = authorization; a.username = username }
            a.used = true; a.busy = true; a
        }
        try {
            val (target, jar) = try {
                authenticate(login, username, password)
            } catch (failure: PocketFailure) {
                lock.withLock { check(login); if (failure.error == PocketError.AUTH_REQUIRED) { attempt.officialPending = true; login.setOfficialPending(true) } }
                throw failure
            }
            val page = consume(login, target, jar, username)
            deliver(login, authorization, page)
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }
    suspend fun completeOfficialResult(login: CardHistoryLogin, resultUrl: String, authorization: TimetableAuthorization): PocketResult<CardHistoryPage> = pocketResult {
        val target = cardUrl(resultUrl)?.takeIf { cardResult(it, true) != null } ?: fail(PocketError.PROTOCOL)
        val attempt = lock.withLock {
            val a = check(login)
            if (a.authorization !== authorization || !a.officialPending || a.consumed) fail(PocketError.SUPERSEDED)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            authorization.run { a.consumed = true; a.busy = true; a.officialPending = false; login.setOfficialPending(false) }
            a
        }
        try {
            val page = consume(login, target, CasBusinessCookies(CasService.CARD, emptyList()), attempt.username ?: fail(PocketError.SUPERSEDED))
            deliver(login, authorization, page)
        } finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }
    private suspend fun deliver(login: CardHistoryLogin, authorization: TimetableAuthorization, page: CardHistoryPage): CardHistoryPage = lock.withLock {
        check(login); authorization.run { check(login) }; page
    }
    private suspend fun authenticate(login: CardHistoryLogin, username: String, password: String): Pair<io.ktor.http.Url, CasBusinessCookies> {
        val service = CasService.CARD
        val entry = parseLoginUrl(CARD_ENTRY) ?: fail(PocketError.PROTOCOL)
        var jar = CasBusinessCookies(service, emptyList())
        val bootstrap = request(login) { http.requestCardBootstrap() }
        lock.withLock { check(login) }
        if (bootstrap.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
        if (bootstrap.status !in setOf(301, 302, 303)) fail(PocketError.PROTOCOL)
        jar = jar.applyResponse(bootstrap.setCookies, entry.encodedPath, now())
        val cas = bootstrap.location?.let(::cardCasEntry) ?: fail(PocketError.PROTOCOL)
        var next = http.submitSavedCas(service, cas, username, password, ::now, { lock.withLock { check(login) } },
            { action -> request(login, action) }, { base, raw -> cardHop(base, raw) })
        val visited = mutableSetOf<String>()
        repeat(12) {
            lock.withLock { check(login) }
            if (cardResult(next) != null) return next to jar
            if (!cardCallback(next) || !visited.add(next.toString())) fail(PocketError.PROTOCOL)
            val response = request(login) { http.requestCardHop(next, jar.optionalHeader(next.encodedPath, now())) }
            lock.withLock { check(login) }
            jar = jar.applyResponse(response.setCookies, next.encodedPath, now())
            val raw = when (response.status) {
                301, 302, 303 -> response.location ?: fail(PocketError.PROTOCOL)
                200 -> cardPageRedirect(response.body) ?: fail(PocketError.AUTH_REQUIRED)
                401, 403, 429 -> fail(PocketError.AUTH_REQUIRED)
                else -> fail(PocketError.UPSTREAM)
            }
            next = cardHop(next, raw) ?: fail(PocketError.PROTOCOL)
        }
        fail(PocketError.PROTOCOL)
    }
    private suspend fun consume(login: CardHistoryLogin, url: io.ktor.http.Url, jar: CasBusinessCookies, username: String): CardHistoryPage {
        val result = cardResult(url) ?: fail(PocketError.PROTOCOL)
        val token = result.direct ?: run {
            val response = request(login) { http.requestCardExchange(result.ticket ?: fail(PocketError.PROTOCOL), jar.optionalHeader("/berserker-auth/oauth/token", now())) }
            lock.withLock { check(login) }
            checkStatus(response.status)
            val json = runCatching { Json.parseToJsonElement(response.body) as? JsonObject }.getOrNull() ?: fail(PocketError.PROTOCOL)
            val value = (json["access_token"] as? JsonPrimitive)?.contentOrNull ?: fail(PocketError.PROTOCOL)
            if (value.isBlank() || value.length > 16384 || value.any { it <= ' ' || it == '\u007f' }) fail(PocketError.PROTOCOL)
            value
        }
        val identity = request(login) { http.requestCardRead(true, token) }
        lock.withLock { check(login) }
        checkStatus(identity.status)
        CardHistoryProtocol.requireIdentity(identity.body, username)
        lock.withLock { check(login) }
        val response = request(login) { http.requestCardRead(false, token) }
        lock.withLock { check(login) }
        checkStatus(response.status)
        return CardHistoryProtocol.parseFirstPage(response.body)
    }
    private fun checkStatus(status: Int) {
        if (status == 401 || status == 403) fail(PocketError.AUTH_REQUIRED)
        if (status != 200) fail(PocketError.UPSTREAM)
    }
}
