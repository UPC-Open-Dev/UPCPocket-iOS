package com.upcpocket.shared.shiguang

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.network.*
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.parameters
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.time.Clock

/** An isolated attempt; WebKit must only pass a main-frame GET callback to the repository. */
class ShiguangLogin internal constructor() {
    internal val lifetime = Job()
    private val authorization = MutableStateFlow<TimetableAuthorization?>(null)
    private val awaitingOfficial = MutableStateFlow(false)
    internal fun setAwaitingOfficial(value: Boolean) { awaitingOfficial.value = value }
    fun canContinueOfficial(): Boolean {
        val gate = authorization.value ?: return false
        var allowed = false
        try { gate.run { allowed = lifetime.isActive && awaitingOfficial.value } } catch (_: Exception) { return false }
        return allowed
    }
    internal fun bind(value: TimetableAuthorization) { authorization.value = value }
    val loginUrl: String get() = CasService.SHIGUANG.loginUrl
    fun isWebCallback(url: String): Boolean = campusCallback(CasService.SHIGUANG, url, false) != null
    fun allowsWebNavigation(url: String): Boolean {
        if (url.length > 16384 || url.any { it <= ' ' || it == '\\' || it == '\u007f' } || '#' in url) return false
        val parsed = parseLoginUrl(url) ?: return false
        if (!parsed.host.equals("cas.upc.edu.cn", true) || !parsed.encodedPath.startsWith("/cas/") || '%' in parsed.encodedPath || "//" in parsed.encodedPath || parsed.encodedPath.split('/').any { it == "." || it == ".." }) return false
        val expected = parseLoginUrl(loginUrl)!!.parameters["service"]
        val values = parsed.parameters.getAll("service")
        if (values != null && values != listOf(expected)) return false
        if (parsed.encodedPath == "/cas/login") {
            if (values != null) return CasService.SHIGUANG.isLogin(parsed)
            val p = parsed.parameters
            return p.names().all { it in setOf("from", "noAutoRedirect") && p.getAll(it)?.size == 1 } &&
                (p["from"] == null || p["from"] == "wap") && (p["noAutoRedirect"] == null || p["noAutoRedirect"] == "1")
        }
        return true
    }
    fun cancelRequests() {
        val gate = authorization.value
        if (gate == null) lifetime.cancel() else try { gate.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
}

class ShiguangActivitiesRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    private val lock = Mutex()
    private class Attempt(val login: ShiguangLogin) {
        var authorization: TimetableAuthorization? = null
        var usedPassword = false
        var usedCallback = false
        var awaitingWeb = false
        var session: CasCookie? = null
        var busy = false
        var jar = CasBusinessCookies(CasService.SHIGUANG, emptyList())
        var ready = false
        var latest = emptyList<ShiguangActivity>()
    }
    private var active: Attempt? = null
    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: ShiguangLogin): Attempt {
        val a = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        a.authorization?.run { }
        return a
    }
    suspend fun beginLogin(): ShiguangLogin = lock.withLock {
        active?.login?.cancelRequests()
        ShiguangLogin().also { active = Attempt(it) }
    }
    suspend fun end(login: ShiguangLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active = null } }
    }
    private suspend fun <T> request(login: ShiguangLogin, action: suspend () -> T): T = coroutineScope {
        val task = async(start = CoroutineStart.LAZY) { action() }
        val registration = login.lifetime.invokeOnCompletion { task.cancel() }
        try {
            lock.withLock {
                val a = check(login)
                val start = { a.authorization?.bind(task); task.start(); Unit }
                if (a.authorization == null) start() else a.authorization!!.run(start)
            }
            task.await()
        } catch (e: CancellationException) {
            currentCoroutineContext().ensureActive()
            lock.withLock { check(login) }
            throw e
        } finally { registration.dispose(); task.cancel() }
    }
    private suspend fun start(login: ShiguangLogin, authorization: TimetableAuthorization, callback: Boolean): Attempt = lock.withLock {
        val a = check(login)
        if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
        if (a.ready || (if (callback) a.usedCallback || !a.awaitingWeb else a.usedPassword)) fail(PocketError.SUPERSEDED)
        if (a.authorization != null && a.authorization !== authorization) fail(PocketError.SUPERSEDED)
        authorization.run { if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED); login.bind(authorization); a.authorization = authorization }
        a.busy = true
        if (callback) { a.usedCallback = true; a.awaitingWeb = false; login.setAwaitingOfficial(false) } else a.usedPassword = true
        a
    }
    private suspend fun finish(a: Attempt) = withContext(NonCancellable) {
        lock.withLock {
            a.busy = false
            if (active === a && a.awaitingWeb && a.login.lifetime.isActive) {
                try { a.authorization?.run { a.login.setAwaitingOfficial(true) } } catch (_: Exception) { a.login.setAwaitingOfficial(false) }
            } else a.login.setAwaitingOfficial(false)
        }
    }
    private suspend fun current(login: ShiguangLogin) { lock.withLock { check(login) } }
    private suspend fun <T> deliver(login: ShiguangLogin, a: Attempt, action: () -> T): T = lock.withLock {
        check(login)
        var result: T? = null
        a.authorization!!.run { if (active !== a || !login.lifetime.isActive) fail(PocketError.SUPERSEDED); result = action() }
        @Suppress("UNCHECKED_CAST") (result as T)
    }
    suspend fun completeSavedLogin(login: ShiguangLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<ShiguangActivityPage> = pocketResult {
        val a = start(login, authorization, false)
        try {
            val entry = parseLoginUrl(CasService.SHIGUANG.loginUrl) ?: fail(PocketError.PROTOCOL)
            val callback = try {
                http.submitSavedCas(CasService.SHIGUANG, entry, username, password, ::now, { current(login) }, { action -> request(login, action) }, { _, raw -> campusCallback(CasService.SHIGUANG, raw, false) })
            } catch (f: PocketFailure) {
                if (f.error == PocketError.AUTH_REQUIRED) deliver(login, a) { a.awaitingWeb = true }
                throw f
            }
            connect(login, a, callback.toString())
        } catch (f: PocketFailure) { current(login); throw f } finally { finish(a) }
    }
    suspend fun completeWebCallback(login: ShiguangLogin, rawCallback: String, authorization: TimetableAuthorization): PocketResult<ShiguangActivityPage> = pocketResult {
        val callback = campusCallback(CasService.SHIGUANG, rawCallback, false) ?: fail(PocketError.PROTOCOL)
        val a = start(login, authorization, true)
        try { connect(login, a, callback.toString()) } catch (f: PocketFailure) { current(login); throw f } finally { finish(a) }
    }
    private suspend fun connect(login: ShiguangLogin, a: Attempt, raw: String): ShiguangActivityPage {
        val service = CasService.SHIGUANG
        var next = campusCallback(service, raw, false) ?: fail(PocketError.PROTOCOL)
        var jar = CasBusinessCookies(service, emptyList())
        val seen = mutableSetOf<String>()
        var finished = false
        repeat(6) {
            if (finished) return@repeat
            if (!seen.add(next.toString())) fail(PocketError.PROTOCOL)
            val response = request(login) { http.requestCampusHop(service, next, jar.optionalHeader(next.encodedPath, now())) }
            current(login)
            jar = jar.applyResponse(response.setCookies, next.encodedPath, now())
            when (response.status) {
                401, 403, 429 -> fail(PocketError.AUTH_REQUIRED)
                301, 302, 303, 307, 308 -> next = response.location?.let { campusHop(service, next, it, false) } ?: fail(PocketError.PROTOCOL)
                200 -> {
                    val redirect = campusShiguangRedirect(response.body)
                    if (redirect == null && response.body.contains("pcRedirectUrl", ignoreCase = true)) fail(PocketError.PROTOCOL)
                    val verificationBody = if (redirect == null) response.body else response.body.replaceFirst(redirect, "")
                    if (isCampusVerificationPage(verificationBody)) fail(PocketError.AUTH_REQUIRED)
                    if (redirect == null) {
                        if (Regex("captcha|verification|verifycode|second.?factor|otp|\\bmfa\\b|验证码|二次验证|滑块|扫码|登录|认证|密码|校验|验证|拒绝|失败|锁定|异常|challenge|login|password|denied|error", RegexOption.IGNORE_CASE).containsMatchIn(response.body)) fail(PocketError.AUTH_REQUIRED)
                        requireSession(jar)
                        if (!isPassiveLanding(response.body)) fail(PocketError.PROTOCOL)
                        finished = true
                    } else {
                        next = campusHop(service, next, redirect, false) ?: fail(PocketError.PROTOCOL)
                        if (next.encodedPath != "/sysmng/login!loginByUserNoForCas.action") fail(PocketError.PROTOCOL)
                    }
                }
                else -> fail(PocketError.UPSTREAM)
            }
        }
        if (!finished) fail(PocketError.PROTOCOL)
        val session = requireSession(jar)
        val pair = readPage(login, jar, 1, "")
        requireSession(pair.second, session)
        return deliver(login, a) { a.jar = pair.second; a.session = session; a.ready = true; a.latest = pair.first.items; pair.first }
    }
    private fun requireSession(jar: CasBusinessCookies, expected: CasCookie? = null): CasCookie {
        val sessions = jar.values.filter { it.name == "SESSION" && it.expiresAt > now() }
        val session = sessions.singleOrNull()?.takeIf { it.path == "/" && it.value.isNotEmpty() } ?: fail(PocketError.AUTH_REQUIRED)
        if (expected != null && (session.value != expected.value || session.domain != expected.domain ||
                session.path != expected.path || session.secure != expected.secure ||
                session.httpOnly != expected.httpOnly || session.hostOnly != expected.hostOnly)) fail(PocketError.AUTH_REQUIRED)
        return session
    }
    private suspend fun invalidateIfAuthenticationFailed(login: ShiguangLogin, a: Attempt, failure: PocketFailure) {
        if (failure.error == PocketError.AUTH_REQUIRED) deliver(login, a) { a.ready = false; a.latest = emptyList(); a.session = null; a.jar = CasBusinessCookies(CasService.SHIGUANG, emptyList()) }
    }
    private suspend fun readPage(login: ShiguangLogin, jar: CasBusinessCookies, page: Int, keyword: String): Pair<ShiguangActivityPage, CasBusinessCookies> {
        val params = ShiguangActivityProtocol.listParameters(page, keyword)
        val response = request(login) { http.requestCampusRead(CasService.SHIGUANG, ShiguangActivityProtocol.LIST_PATH, parameters { params.forEach { (k, v) -> append(k, v) } }, null, jar.headerFor(ShiguangActivityProtocol.LIST_PATH, now())) }
        current(login)
        if (response.status in 300..399 || response.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
        if (response.status != 200) fail(PocketError.UPSTREAM)
        return ShiguangActivityProtocol.list(response.body, page) to jar.applyResponse(response.setCookies, ShiguangActivityProtocol.LIST_PATH, now())
    }
    private suspend fun beginRead(login: ShiguangLogin): Attempt = lock.withLock {
        val a = check(login)
        if (!a.ready) fail(PocketError.AUTH_REQUIRED)
        if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
        a.busy = true; a
    }
    suspend fun page(login: ShiguangLogin, page: Int, keyword: String): PocketResult<ShiguangActivityPage> = pocketResult {
        val a = beginRead(login)
        try {
            requireSession(a.jar, a.session ?: fail(PocketError.AUTH_REQUIRED))
            val result = readPage(login, a.jar, page, keyword); requireSession(result.second, a.session ?: fail(PocketError.AUTH_REQUIRED))
            deliver(login, a) { a.jar = result.second; a.latest = result.first.items; result.first }
        } catch (f: PocketFailure) { current(login); invalidateIfAuthenticationFailed(login, a, f); throw f } finally { finish(a) }
    }
    suspend fun detail(login: ShiguangLogin, activity: ShiguangActivity): PocketResult<ShiguangActivityDetail> = pocketResult {
        val a = beginRead(login)
        try {
            lock.withLock { check(login); if (a.latest.none { it === activity }) fail(PocketError.INVALID_INPUT) }
            val target = ShiguangActivityProtocol.detailRequest(activity)
            val jar = a.jar
            requireSession(jar, a.session ?: fail(PocketError.AUTH_REQUIRED))
            val response = request(login) { http.requestCampusRead(CasService.SHIGUANG, target.path, parameters { target.parameters.forEach { (k, v) -> append(k, v) } }, null, jar.headerFor(target.path, now())) }
            current(login)
            if (response.status in 300..399 || response.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
            if (response.status != 200) fail(PocketError.UPSTREAM)
            val next = jar.applyResponse(response.setCookies, target.path, now()); requireSession(next, a.session ?: fail(PocketError.AUTH_REQUIRED))
            val result = ShiguangActivityProtocol.detail(response.body)
            deliver(login, a) { a.jar = next; result }
        } catch (f: PocketFailure) { current(login); invalidateIfAuthenticationFailed(login, a, f); throw f } finally { finish(a) }
    }
}

/** Accept only a complete, inert HTML document with simple presentation tags and plain text. */
private fun isPassiveLanding(body: String): Boolean {
    if (body.length > 200_000 || '&' in body) return false
    val tags = setOf("html", "head", "body", "title", "div", "span", "p", "br")
    val stack = mutableListOf<String>()
    var started = false
    var ended = false
    var pos = 0
    for (token in Regex("<[^>]*>|[^<]+").findAll(body)) {
        if (token.range.first != pos) return false
        pos = token.range.last + 1
        val text = token.value
        if (!text.startsWith('<')) {
            if ((!started || ended) && text.isNotBlank()) return false
            if (text.any { it < ' ' && it !in "\r\n\t" }) return false
            continue
        }
        val match = Regex("<(/?)([A-Za-z]+)\\s*(/?)>").matchEntire(text) ?: return false
        val closing = match.groupValues[1].isNotEmpty()
        val name = match.groupValues[2].lowercase()
        val selfClosing = match.groupValues[3].isNotEmpty()
        if (name !in tags || ended) return false
        if (closing) {
            if (selfClosing || stack.lastOrNull() != name) return false
            stack.removeAt(stack.lastIndex)
            if (name == "html") ended = true
        } else {
            if (!started) { if (name != "html" || selfClosing) return false; started = true }
            else if (name == "html" || stack.isEmpty()) return false
            if (name != "br") {
                if (selfClosing || stack.size >= 64) return false
                stack.add(name)
            }
        }
    }
    return pos == body.length && started && ended && stack.isEmpty()
}
