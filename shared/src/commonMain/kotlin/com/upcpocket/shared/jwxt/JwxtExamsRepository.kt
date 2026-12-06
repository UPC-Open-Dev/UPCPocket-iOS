// JWXT protocol references UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.network.CasBusinessCookies
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.JwxtRead
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.campusCallback
import com.upcpocket.shared.network.campusHop
import com.upcpocket.shared.network.campusJwxtLogin
import com.upcpocket.shared.network.submitSavedCas
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.Parameters
import io.ktor.http.parameters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Clock

class JwxtExamsRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    private class Attempt(val login: JwxtLogin) {
        var authorization: TimetableAuthorization? = null
        var used = false
        var busy = false
        var cookies: CasBusinessCookies? = null
        var options: JwxtExamOptionsResult? = null
        var inClassOptions: JwxtExamOptionsResult? = null
        var deferredOptions: JwxtExamOptionsResult? = null
        var studentId: String? = null
        var studentProfile: JwxtAcademicPage? = null
        val academicOptions = mutableMapOf<JwxtAcademicPageKind, JwxtAcademicOptions>()
        var gradeDetails = emptyMap<JwxtAcademicRow, Parameters>()
        var classroomOptions: JwxtClassroomOptions? = null
    }
    private val lock = Mutex()
    private var active: Attempt? = null
    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: JwxtLogin): Attempt {
        val attempt = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        attempt.authorization?.run { }
        return attempt
    }
    suspend fun beginLogin(): JwxtLogin = lock.withLock {
        active?.login?.cancelRequests()
        JwxtLogin().also { active = Attempt(it) }
    }
    suspend fun end(login: JwxtLogin) = withContext(NonCancellable) {
        lock.withLock { if (active?.login === login) { login.cancelRequests(); active = null } }
    }
    private suspend fun <T> request(login: JwxtLogin, action: suspend () -> T): T = coroutineScope {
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
    private fun <T> commit(login: JwxtLogin, attempt: Attempt, action: () -> T): T {
        check(login)
        var result: T? = null
        val perform = {
            if (active !== attempt || !login.lifetime.isActive) fail(PocketError.SUPERSEDED)
            result = action()
        }
        attempt.authorization?.run(perform) ?: perform()
        @Suppress("UNCHECKED_CAST") return result as T
    }
    suspend fun completeSavedLogin(login: JwxtLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<JwxtExamOptionsResult> = pocketResult {
        val attempt = lock.withLock {
            val a = check(login)
            if (a.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (a.used) fail(PocketError.SUPERSEDED)
            authorization.run { if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED); login.bind(authorization); a.authorization = authorization }
            a.used = true; a.busy = true; a
        }
        try {
            val bootstrap = request(login) { http.requestCampusBootstrap() }
            lock.withLock { check(login) }
            if (bootstrap.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
            val entry = campusJwxtLogin(bootstrap) ?: fail(PocketError.PROTOCOL)
            var jar = CasBusinessCookies(CasService.JWXT, emptyList())
            val origin = io.ktor.http.Url("https://jwxt.upc.edu.cn/sso.jsp")
            jar = jar.applyResponse(bootstrap.setCookies, origin.encodedPath, now())
            var next = http.submitSavedCas(CasService.JWXT, entry, username, password, ::now,
                { lock.withLock { check(login) } }, { action -> request(login, action) },
                { _, raw -> campusCallback(CasService.JWXT, raw, bootstrap.hsts) })
            val seen = mutableSetOf<String>()
            var passedXk = false
            var home = false
            repeat(6) {
                if (home) return@repeat
                lock.withLock { check(login) }
                if (!seen.add(next.toString())) fail(PocketError.PROTOCOL)
                if (next.encodedPath == "/jsxsd/xk/LoginToXk") passedXk = true
                val response = request(login) { http.requestCampusHop(CasService.JWXT, next, jar.optionalHeader(next.encodedPath, now())) }
                lock.withLock { check(login) }
                jar = jar.applyResponse(response.setCookies, next.encodedPath, now())
                when (response.status) {
                    401, 403, 429 -> fail(PocketError.AUTH_REQUIRED)
                    301, 302, 303, 307, 308 -> {
                        val raw = response.location ?: fail(PocketError.PROTOCOL)
                        next = campusHop(CasService.JWXT, next, raw, bootstrap.hsts) ?: fail(PocketError.PROTOCOL)
                    }
                    200 -> {
                        if (!passedXk || next.encodedPath != "/jsxsd/framework/xsMainV.htmlx" || response.body.isBlank() ||
                            JwxtHtmlLite.isCasLoginStub(response.body) || !response.body.contains("<html", true) || !response.body.contains("/jsxsd/", true)) fail(PocketError.PROTOCOL)
                        home = true
                    }
                    else -> fail(PocketError.UPSTREAM)
                }
            }
            if (!home) fail(PocketError.PROTOCOL)
            var identity = verifyIdentity(login, jar, username)
            jar = identity.cookies
            val selected = read(login, jar, JwxtRead.ARRANGEMENT_OPTIONS, null)
            if (sameSession(jar, selected.second)) {
                jar = selected.second
            } else {
                identity = verifyIdentity(login, selected.second, username)
                jar = identity.cookies
            }
            val options = JwxtExamProtocol.parseOptions(selected.first)
            if (options.status == JwxtExamStatus.AUTH_REQUIRED) fail(PocketError.AUTH_REQUIRED)
            if (options.status != JwxtExamStatus.SUCCESS || options.terms.isEmpty() || options.categories.isEmpty()) fail(PocketError.PROTOCOL)
            lock.withLock {
                commit(login, attempt) {
                    attempt.cookies = jar
                    attempt.options = options
                    attempt.studentId = username
                    attempt.studentProfile = identity.profile
                    options
                }
            }
        } catch (failure: PocketFailure) { lock.withLock { check(login) }; throw failure }
        finally { withContext(NonCancellable) { lock.withLock { attempt.busy = false } } }
    }
    suspend fun query(login: JwxtLogin, termId: String, categoryId: String): PocketResult<JwxtExamResult> =
        readSection(login, JwxtRead.ARRANGEMENTS, form = { examForm(it.options, termId, categoryId) }) { html ->
            JwxtExamProtocol.parseArrangements(html).also { requireResult(it.status) }
        }

    suspend fun loadInClassOptions(login: JwxtLogin): PocketResult<JwxtExamOptionsResult> =
        readSection(login, JwxtRead.IN_CLASS_OPTIONS, record = { attempt, options -> attempt.inClassOptions = options }) { html ->
            JwxtExamProtocol.parseOptions(html).also {
                requireResult(it.status)
                if (it.terms.isEmpty() || it.categories.isEmpty()) fail(PocketError.PROTOCOL)
            }
        }

    suspend fun queryInClass(
        login: JwxtLogin, termId: String, categoryId: String,
    ): PocketResult<JwxtExamTable<JwxtInClassExam>> =
        readSection(login, JwxtRead.IN_CLASS, form = { examForm(it.inClassOptions, termId, categoryId) }) { html ->
            JwxtExamProtocol.parseInClassExams(html).also { requireResult(it.status) }
        }

    suspend fun queryLevel(login: JwxtLogin): PocketResult<JwxtExamTable<JwxtLevelExam>> =
        readSection(login, JwxtRead.LEVEL) { html ->
            JwxtExamProtocol.parseLevelExams(html).also { requireResult(it.status) }
        }

    suspend fun loadDeferredOptions(login: JwxtLogin): PocketResult<JwxtExamOptionsResult> =
        readSection(login, JwxtRead.DEFERRED_OPTIONS, record = { attempt, options -> attempt.deferredOptions = options }) { html ->
            JwxtExamProtocol.parseDeferredOptions(html).also { requireResult(it.status) }
        }

    suspend fun queryDeferred(login: JwxtLogin, termId: String): PocketResult<JwxtExamTable<JwxtDeferredExam>> =
        readSection(login, JwxtRead.DEFERRED, form = { attempt ->
            val options = attempt.deferredOptions ?: fail(PocketError.INVALID_INPUT)
            requireTerm(options, termId)
            parameters { append("xnxqid", termId); append("kch", ""); append("iswfmes", "") }
        }) { html ->
            JwxtExamProtocol.parseDeferredExams(html).also { requireResult(it.status) }
        }

    suspend fun queryMakeupStatus(login: JwxtLogin): PocketResult<JwxtMakeupStatus> =
        readSection(login, JwxtRead.MAKEUP_STATUS, parse = JwxtExamProtocol::parseMakeupStatus)

    suspend fun queryAcademic(
        login: JwxtLogin, kind: JwxtAcademicPageKind, term: String?, secondary: String?, page: Int,
    ): PocketResult<JwxtAcademicPage> = pocketResult {
        verifiedRead(login, record = { attempt, result: JwxtAcademicRead ->
            result.page.options?.let { attempt.academicOptions[kind] = it }
            result.gradeDetails?.let { attempt.gradeDetails = it }
        }) { attempt ->
            if (kind == JwxtAcademicPageKind.PROFILE) {
                if (term != null || secondary != null || page != 1) fail(PocketError.INVALID_INPUT)
                JwxtAcademicRead(attempt.studentProfile ?: fail(PocketError.AUTH_REQUIRED))
            } else academicRead(kind, attempt.academicOptions[kind], term, secondary, page)
        }.page
    }

    suspend fun queryGradeDetail(login: JwxtLogin, row: JwxtAcademicRow): PocketResult<JwxtAcademicPage> = pocketResult {
        verifiedRead(login) { attempt ->
            val query = attempt.gradeDetails[row] ?: fail(PocketError.INVALID_INPUT)
            JwxtAcademicProtocol.gradeDetail(get(JwxtRead.GRADE_DETAIL, query), row.title)
        }
    }

    suspend fun loadClassroomOptions(
        login: JwxtLogin, campus: String?, term: String?, periodMode: String?,
    ): PocketResult<JwxtClassroomOptions> = pocketResult {
        verifiedRead(login, record = { attempt, value: JwxtClassroomOptions -> attempt.classroomOptions = value }) { attempt ->
            classroomOptions(attempt.classroomOptions, campus, term, periodMode)
        }
    }

    suspend fun queryClassroom(login: JwxtLogin, selection: JwxtClassroomSelection): PocketResult<JwxtAcademicPage> = pocketResult {
        verifiedRead(login) { attempt ->
            val options = attempt.classroomOptions ?: fail(PocketError.INVALID_INPUT)
            classroomGrid(options, selection)
        }
    }

    private fun requireTerm(options: JwxtExamOptionsResult, termId: String) {
        if (termId.length > 256 || options.terms.count { it.value == termId } != 1) fail(PocketError.INVALID_INPUT)
    }

    private fun examForm(options: JwxtExamOptionsResult?, termId: String, categoryId: String): Parameters {
        if (options == null) fail(PocketError.INVALID_INPUT)
        requireTerm(options, termId)
        val category = options.categories.singleOrNull { it.value == categoryId }
        if (category == null || categoryId.length > 256) fail(PocketError.INVALID_INPUT)
        return parameters { append("xnxqid", termId); append("xqlb", categoryId); append("xqlbmc", category.label) }
    }

    private fun requireResult(status: JwxtExamStatus) {
        when (status) {
            JwxtExamStatus.AUTH_REQUIRED -> fail(PocketError.AUTH_REQUIRED)
            JwxtExamStatus.SUCCESS, JwxtExamStatus.EMPTY -> Unit
            else -> fail(PocketError.PROTOCOL)
        }
    }

    private suspend fun <T : Any> readSection(
        login: JwxtLogin,
        endpoint: JwxtRead,
        form: (Attempt) -> Parameters? = { null },
        record: (Attempt, T) -> Unit = { _, _ -> },
        parse: (String) -> T,
    ): PocketResult<T> = pocketResult {
        verifiedRead(login, record) { attempt ->
            parse(form(attempt)?.let { post(endpoint, it) } ?: get(endpoint))
        }
    }

    private suspend fun <T : Any> verifiedRead(
        login: JwxtLogin,
        record: (Attempt, T) -> Unit = { _, _ -> },
        operation: suspend JwxtVerifiedReader.(Attempt) -> T,
    ): T {
        val attempt = lock.withLock {
            val attempt = check(login)
            if (attempt.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (attempt.cookies == null || attempt.studentId == null) fail(PocketError.AUTH_REQUIRED)
            attempt.busy = true
            attempt
        }
        try {
            var jar = attempt.cookies ?: fail(PocketError.AUTH_REQUIRED)
            val expected = attempt.studentId ?: fail(PocketError.AUTH_REQUIRED)
            var profile = attempt.studentProfile
            val reader = JwxtVerifiedReader { endpoint, query, payload ->
                val (html, responseJar) = read(login, jar, endpoint, payload, query)
                if (sameSession(jar, responseJar)) {
                    jar = responseJar
                } else {
                    val identity = verifyIdentity(login, responseJar, expected)
                    jar = identity.cookies
                    profile = identity.profile
                }
                html
            }
            val result = reader.operation(attempt)
            return lock.withLock {
                commit(login, attempt) {
                    attempt.cookies = jar
                    attempt.studentProfile = profile
                    record(attempt, result)
                    result
                }
            }
        } catch (failure: PocketFailure) {
            lock.withLock {
                check(login)
                if (failure.error == PocketError.AUTH_REQUIRED) {
                    attempt.cookies = null
                    attempt.options = null
                    attempt.inClassOptions = null
                    attempt.deferredOptions = null
                    attempt.studentId = null
                    attempt.studentProfile = null
                    attempt.academicOptions.clear()
                    attempt.gradeDetails = emptyMap()
                    attempt.classroomOptions = null
                }
            }
            throw failure
        } finally {
            withContext(NonCancellable) { lock.withLock { attempt.busy = false } }
        }
    }

    // Compare the effective business jar, including scope and security attributes, but not expiry:
    // a same-value renewal does not change the session identity.
    private fun sameSession(first: CasBusinessCookies, second: CasBusinessCookies): Boolean {
        val time = now()
        fun signature(jar: CasBusinessCookies) = jar.values.filter { it.expiresAt > time }
            .map { it.copy(expiresAt = Long.MAX_VALUE) }.toSet()
        return signature(first) == signature(second)
    }

    private class VerifiedIdentity(val cookies: CasBusinessCookies, val profile: JwxtAcademicPage)

    private suspend fun verifyIdentity(login: JwxtLogin, initial: CasBusinessCookies, expected: String): VerifiedIdentity {
        var current = initial
        repeat(3) {
            val response = read(login, current, JwxtRead.IDENTITY, null)
            val identity = JwxtExamProtocol.parseIdentity(response.first)
            if (identity.status != JwxtExamStatus.SUCCESS || identity.studentId != expected) fail(PocketError.AUTH_REQUIRED)
            if (sameSession(current, response.second)) {
                return VerifiedIdentity(response.second, JwxtAcademicProtocol.profile(response.first, expected))
            }
            current = response.second
        }
        fail(PocketError.AUTH_REQUIRED)
    }

    private suspend fun read(
        login: JwxtLogin, jar: CasBusinessCookies, endpoint: JwxtRead, form: Parameters?, query: Parameters = Parameters.Empty,
    ): Pair<String, CasBusinessCookies> {
        val path = endpoint.path
        val response = request(login) { http.requestCampusRead(CasService.JWXT, path, query, form, jar.headerFor(path, now())) }
        lock.withLock { check(login) }
        if (response.status in 300..399 || response.status in setOf(401, 403, 429)) fail(PocketError.AUTH_REQUIRED)
        if (response.status != 200) fail(PocketError.UPSTREAM)
        return response.body to jar.applyResponse(response.setCookies, path, now())
    }
}
