package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import io.ktor.http.parameters
import kotlinx.coroutines.NonCancellable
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
        var synced = false
        var cookies: List<GradesWebCookie> = emptyList()
        var index: GradesIndex? = null
    }

    private fun now() = clock.now().toEpochMilliseconds()
    private fun check(login: GradesLogin): Attempt =
        active?.takeIf { it.login === login } ?: fail(PocketError.SUPERSEDED)

    suspend fun beginLogin(): GradesLogin = lock.withLock {
        active?.cookies = emptyList()
        GradesLogin().also { active = Attempt(it) }
    }

    suspend fun end(login: GradesLogin) = withContext(NonCancellable) {
        lock.withLock {
            if (active?.login === login) {
                active?.cookies = emptyList()
                active = null
            }
        }
    }

    suspend fun completeLogin(
        login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>,
    ): PocketResult<GradesIndex> = pocketResult {
        val attempt = lock.withLock {
            val current = check(login)
            if (current.busy) fail(PocketError.LOGIN_IN_PROGRESS)
            if (current.handed) fail(PocketError.SUPERSEDED)
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            current.busy = true
            current.handed = true
            current
        }
        try {
            val scoped = cookies.filter { validCookie(it, now()) }.distinctBy { it.name to it.path }
            val parsed = index(http.request(GradesEndpoint.INDEX, scoped, now()))
            lock.withLock {
                check(login)
                attempt.cookies = scoped
                attempt.index = parsed
                parsed
            }
        } catch (failure: PocketFailure) {
            lock.withLock { check(login) }
            throw failure
        } finally {
            withContext(NonCancellable) {
                lock.withLock {
                    attempt.busy = false
                    if (attempt.index == null) attempt.cookies = emptyList()
                }
            }
        }
    }

    suspend fun syncTerms(login: GradesLogin): PocketResult<GradesReport> = pocketResult {
        val attempt = lock.withLock {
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
                lock.withLock { check(login) }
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
                    val requestCookies = lock.withLock { check(login); attempt.cookies }
                    val rows = courses(http.request(GradesEndpoint.DATA, requestCookies, now(), form), term)
                    lock.withLock { check(login) }
                    results.add(GradesTermResult(term, GradesTermState.LOADED, rows, null, now()))
                } catch (failure: PocketFailure) {
                    lock.withLock { check(login) }
                    results.add(GradesTermResult(term, GradesTermState.FAILED, emptyList(), failure.error, null))
                    if (failure.error == PocketError.AUTH_REQUIRED) {
                        expired = true
                        lock.withLock { check(login); attempt.cookies = emptyList() }
                    }
                }
            }
            lock.withLock { check(login); GradesReport(idx, results) }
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
