package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.authenticateSavedCas
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.parameters
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Clock

class GradesRepository internal constructor(private val http: GradesHttp, private val clock: Clock) {
    private val lock = Mutex()
    private var active: Attempt? = null

    private class Attempt(val login: GradesLogin) {
        var busy = false
        var handed = false
        var passwordAttempted = false
        var authorization: TimetableAuthorization? = null
        var synced = false
        var cookies: List<GradesWebCookie> = emptyList()
        var index: GradesIndex? = null
    }

    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: GradesLogin): Attempt {
        val attempt = active?.takeIf { it.login === login && login.lifetime.isActive } ?: fail(PocketError.SUPERSEDED)
        attempt.authorization?.run {}
        return attempt
    }

    private suspend fun <T> request(login: GradesLogin, action: suspend () -> T): T = coroutineScope {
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

    suspend fun beginLogin(): GradesLogin = lock.withLock {
        active?.login?.cancelRequests()
        active?.cookies = emptyList()
        GradesLogin().also { active = Attempt(it) }
    }

    suspend fun end(login: GradesLogin) = withContext(NonCancellable) {
        lock.withLock {
            if (active?.login === login) {
                active?.login?.cancelRequests()
                active?.cookies = emptyList()
                active = null
            }
        }
    }

    suspend fun completeLogin(login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>): PocketResult<GradesIndex> =
        completeWeb(login, landingUrl, cookies, null)

    suspend fun completeAuthorizedLogin(login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>, authorization: TimetableAuthorization): PocketResult<GradesIndex> =
        completeWeb(login, landingUrl, cookies, authorization)

    private suspend fun completeWeb(login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>, authorization: TimetableAuthorization?): PocketResult<GradesIndex> = pocketResult {
        val attempt = lock.withLock {
            val current = check(login)
            if (current.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (current.handed) fail(PocketError.SUPERSEDED)
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            if (authorization != null) {
                if (current.authorization != null && current.authorization !== authorization) fail(PocketError.SUPERSEDED)
                authorization.run {
                    if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                    login.bindAuthorization(authorization)
                    current.authorization = authorization
                }
            }
            current.busy = true
            current.handed = true
            current
        }
        try {
            val scoped = cookies.filter { validCookie(it, now()) }.distinctBy { it.name to it.path }
            verifyIndex(login, attempt, scoped)
        } finally { finish(attempt) }
    }

    suspend fun completeSavedLogin(login: GradesLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<GradesIndex> = pocketResult {
        val attempt = lock.withLock {
            val current = check(login)
            if (current.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (current.passwordAttempted || current.handed) fail(PocketError.SUPERSEDED)
            if (current.authorization != null && current.authorization !== authorization) fail(PocketError.SUPERSEDED)
            authorization.run {
                if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                login.bindAuthorization(authorization)
                current.authorization = authorization
            }
            current.passwordAttempted = true
            current.busy = true
            current
        }
        try {
            val cookies = SchoolHttp(http.client).authenticateSavedCas(CasService.GRADES, username, password, ::now,
                { lock.withLock { check(login) } }, { action -> request(login, action) })
            val scoped = cookies.values.map { GradesWebCookie(it.name, it.value, it.domain, it.path, it.expiresAt) }
                .filter { validCookie(it, now()) }
            verifyIndex(login, attempt, scoped)
        } catch (failure: PocketFailure) {
            lock.withLock { check(login) }
            throw failure
        } finally { finish(attempt) }
    }

    private suspend fun verifyIndex(login: GradesLogin, attempt: Attempt, cookies: List<GradesWebCookie>): GradesIndex {
        val response = try { request(login) { http.request(GradesEndpoint.INDEX, cookies, now()) } }
        catch (failure: PocketFailure) { lock.withLock { check(login) }; throw failure }
        val parsed = index(response.document)
        val updated = updateGradeCookies(cookies, response.setCookies, INDEX, now())
        return lock.withLock {
            check(login)
            val commit = {
                if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                attempt.cookies = updated
                attempt.index = parsed
                attempt.handed = true
            }
            if (attempt.authorization == null) commit() else attempt.authorization!!.run(commit)
            parsed
        }
    }

    private suspend fun finish(attempt: Attempt) = withContext(NonCancellable) {
        lock.withLock { attempt.busy = false; if (attempt.index == null) attempt.cookies = emptyList() }
    }

    suspend fun syncTerms(login: GradesLogin): PocketResult<GradesReport> =
        syncTermsWhileCurrent(login) { true }

    suspend fun syncTermsWhileCurrent(
        login: GradesLogin,
        isCurrent: () -> Boolean,
    ): PocketResult<GradesReport> = pocketResult {
        fun checkCurrent() {
            check(login)
            if (!isCurrent()) fail(PocketError.SUPERSEDED)
        }
        val attempt = lock.withLock {
            checkCurrent()
            val current = check(login)
            if (current.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (current.index == null) fail(PocketError.AUTH_REQUIRED)
            if (current.synced) fail(PocketError.SUPERSEDED)
            current.busy = true
            current.synced = true
            current
        }
        try {
            val idx = attempt.index ?: fail(PocketError.AUTH_REQUIRED)
            val results = mutableListOf<GradesTermResult>()
            var expired = false
            for (term in idx.terms) {
                lock.withLock { checkCurrent() }
                if (expired) {
                    results.add(GradesTermResult(term, GradesTermState.NOT_REQUESTED, emptyList(), null, null))
                    continue
                }
                try {
                    val form = parameters {
                        append("year", term.year)
                        append("xq", term.term)
                        append("kcmc", "")
                    }
                    val requestCookies = lock.withLock { checkCurrent(); attempt.cookies }
                    val response = request(login) { http.request(GradesEndpoint.DATA, requestCookies, now(), form) }
                    lock.withLock { checkCurrent() }
                    val rows = courses(response.document, term)
                    lock.withLock {
                        checkCurrent()
                        val commit = {
                            if (!login.lifetime.isActive) fail(PocketError.SUPERSEDED)
                            attempt.cookies = updateGradeCookies(requestCookies, response.setCookies, DATA, now())
                        }
                        if (attempt.authorization == null) commit() else attempt.authorization!!.run(commit)
                    }
                    results.add(GradesTermResult(term, GradesTermState.LOADED, rows, null, now()))
                } catch (failure: PocketFailure) {
                    lock.withLock { checkCurrent() }
                    results.add(GradesTermResult(term, GradesTermState.FAILED, emptyList(), failure.error, null))
                    if (failure.error == PocketError.AUTH_REQUIRED) {
                        expired = true
                        lock.withLock { checkCurrent(); attempt.cookies = emptyList() }
                    }
                }
            }
            lock.withLock {
                checkCurrent()
                var report: GradesReport? = null
                val deliver = {
                    if (active !== attempt || !login.lifetime.isActive || !isCurrent()) fail(PocketError.SUPERSEDED)
                    report = GradesReport(idx, results)
                }
                if (attempt.authorization == null) deliver() else attempt.authorization!!.run(deliver)
                report ?: fail(PocketError.SUPERSEDED)
            }
        } finally {
            withContext(NonCancellable) {
                lock.withLock {
                    attempt.busy = false
                    attempt.cookies = emptyList()
                }
            }
        }
    }
}
