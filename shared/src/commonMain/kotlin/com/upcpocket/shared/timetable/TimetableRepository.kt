package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.pocketResult
import io.ktor.http.parameters
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Clock

class TimetableRepository internal constructor(
    private val http: SchoolHttp,
    private val cache: TimetableCache,
    private val clock: Clock,
) {
    private val state = Mutex()
    private val requests = Mutex()
    private var pendingLogin: TimetableLogin? = null
    private var session: Session? = null
    private var cacheBlocked = false
    private var activeRequest: Job? = null

    suspend fun beginLogin(): TimetableLogin = state.withLock {
        activeRequest?.cancel()
        activeRequest = null
        session = null
        TimetableLogin().also { pendingLogin = it }
    }

    suspend fun cancelLogin(login: TimetableLogin) = state.withLock {
        if (pendingLogin === login) {
            activeRequest?.cancel()
            activeRequest = null
            pendingLogin = null
        }
    }

    suspend fun completeLogin(
        login: TimetableLogin,
        landingUrl: String,
        cookies: List<TimetableWebCookie>,
    ): PocketResult<TimetableIndex> = pocketResult {
        requests.withLock {
            state.withLock { checkAttempt(login) }
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            verifyLogin(login, TimetableCookies.fromWeb(cookies, now()))
        }
    }

    suspend fun completeAuthorizedLogin(
        login: TimetableLogin,
        landingUrl: String,
        cookies: List<TimetableWebCookie>,
        authorization: TimetableAuthorization,
    ): PocketResult<TimetableIndex> = pocketResult {
        requests.withLock {
            state.withLock {
                checkAttempt(login)
                if (login.authorization != null && login.authorization !== authorization) fail(PocketError.SUPERSEDED)
                checkAuthorization(authorization)
                login.authorization = authorization
            }
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            verifyLogin(login, TimetableCookies.fromWeb(cookies, now()))
        }
    }

    /**
     * Attempts a regular password form once after an explicit user action. When the school
     * requires interaction, AUTH_REQUIRED leaves the attempt available for completeLogin.
     */
    suspend fun completeSavedLogin(
        login: TimetableLogin,
        username: String,
        password: String,
        authorization: TimetableAuthorization,
    ): PocketResult<TimetableIndex> = pocketResult {
        requests.withLock {
            state.withLock {
                checkAttempt(login)
                if (login.authorization != null) fail(PocketError.AUTH_REQUIRED)
                checkAuthorization(authorization)
                login.authorization = authorization
            }
            val cookies = try {
                http.authenticateTimetable(login, username, password, ::now, {
                    state.withLock { checkAttempt(login) }
                }, { action -> authorizedRequest(login.authorization, { checkAttempt(login) }, action) })
            } catch (failure: PocketFailure) {
                state.withLock { checkAttempt(login) }
                throw failure
            }
            verifyLogin(login, cookies)
        }
    }

    private suspend fun verifyLogin(login: TimetableLogin, cookies: TimetableCookies): TimetableIndex {
        state.withLock { checkAttempt(login) }
        val index = try {
            readIndex(cookies, login.authorization) { checkAttempt(login) }
        } catch (failure: PocketFailure) {
            state.withLock { checkAttempt(login) }
            throw failure
        }
        state.withLock {
            checkAttempt(login)
            withContext(NonCancellable) {
                val authorization = login.authorization
                cache.replace(TimetableSnapshot(index.value)) { action -> runAuthorized(authorization, action) }
                cacheBlocked = false
                session = Session(index.cookies, authorization)
                pendingLogin = null
            }
        }
        return index.value
    }

    /** A nil result indicates that the local session and its cached data were cleared. */
    suspend fun signOut(): PocketError? = state.withLock {
        withContext(NonCancellable) {
            activeRequest?.cancel()
            activeRequest = null
            session = null
            pendingLogin = null
            cacheBlocked = true
            try {
                cache.clear()
                cacheBlocked = false
                null
            } catch (failure: PocketFailure) {
                failure.error
            }
        }
    }

    suspend fun cachedIndex(): PocketResult<TimetableIndex> = pocketResult {
        state.withLock { readCache().index }
    }

    suspend fun cachedWeek(year: String, term: String, week: Int): PocketResult<TimetableWeek> = pocketResult {
        validateWeekRequest(year, term, week)
        state.withLock {
            readCache().weeks.firstOrNull { it.term.year == year && it.term.term == term && it.week == week }
                ?: fail(PocketError.CACHE_MISSING)
        }
    }

    /** Reads a complete cached week covering the campus date without opening a session. */
    suspend fun cachedWeekForDate(date: String): PocketResult<TimetableWeek> = pocketResult {
        val campusDate = schoolDate(date) ?: fail(PocketError.INVALID_INPUT)
        state.withLock {
            val snapshot = readCache()
            val matching = snapshot.weeks.filter { campusDate.toString() in it.dates }
            if (matching.isEmpty()) fail(PocketError.CACHE_MISSING)
            if (matching.size == 1) return@withLock matching.single()
            val byTerm = matching.groupBy { it.term.year to it.term.term }
            fun contains(term: TimetableTerm): Boolean {
                val start = schoolDate(term.startDate)?.toEpochDays() ?: fail(PocketError.PROTOCOL)
                if (term.totalWeeks !in 1..MAX_TEACHING_WEEKS) fail(PocketError.PROTOCOL)
                val day = campusDate.toEpochDays()
                return day >= start && day < start + term.totalWeeks.toLong() * 7
            }
            val datedTerms = byTerm.filterValues { weeks -> weeks.any { contains(it.term) } }.keys
            val current = snapshot.index.currentTerm?.takeIf { contains(it) }?.let { it.year to it.term }
            val selected = when {
                datedTerms.size == 1 -> datedTerms.single()
                datedTerms.size > 1 -> current?.takeIf { it in datedTerms } ?: fail(PocketError.PROTOCOL)
                current != null && current in byTerm -> current
                byTerm.size == 1 -> byTerm.keys.single()
                else -> fail(PocketError.PROTOCOL)
            }
            val weeks = byTerm.getValue(selected)
            if (weeks.map { it.week }.distinct().size > 1) fail(PocketError.PROTOCOL)
            val newest = weeks.filter { it.fetchedAtEpochMillis == weeks.maxOf(TimetableWeek::fetchedAtEpochMillis) }.distinct()
            newest.singleOrNull() ?: fail(PocketError.PROTOCOL)
        }
    }

    suspend fun refreshIndex(): PocketResult<TimetableIndex> = pocketResult {
        useSession { active ->
            val index = readIndex(active.cookies, active.authorization) { checkSession(active) }
            state.withLock {
                checkSession(active)
                val terms = index.value.terms.toSet()
                val compatible = cache.read()?.weeks.orEmpty().filter { it.term in terms }
                withContext(NonCancellable) {
                    cache.replace(TimetableSnapshot(index.value, compatible)) { action -> runAuthorized(active.authorization, action) }
                    active.cookies = index.cookies
                }
            }
            index.value
        }
    }

    suspend fun syncWeek(year: String, term: String, week: Int): PocketResult<TimetableWeek> = pocketResult {
        validateWeekRequest(year, term, week)
        useSession { active ->
            val before = state.withLock {
                checkSession(active)
                readCache().also { checkSession(active) }
            }
            val selected = before.index.terms.firstOrNull { it.year == year && it.term == term }
                ?: fail(PocketError.INVALID_INPUT)
            if (week !in 1..selected.totalWeeks) fail(PocketError.INVALID_INPUT)

            val form = parameters {
                append("year", selected.year)
                append("term", selected.term)
                append("week", week.toString())
                append("type", "2")
            }
            val endpoint = SchoolEndpoint.TIMETABLE_WEEK
            val response = authorizedRequest(active.authorization, { checkSession(active) }) { http.request(endpoint, form, active.cookies.headerFor(endpoint.path, now())) }
            val result = TimetableProtocol.week(response.document, selected, week, now())
            val remaining = before.weeks.filterNot { it.term == selected && it.week == week }
            state.withLock {
                checkSession(active)
                withContext(NonCancellable) {
                    cache.replace(before.copy(weeks = remaining + result)) { action -> runAuthorized(active.authorization, action) }
                    active.cookies = active.cookies.applyResponse(response.setCookies, endpoint.path, now())
                }
            }
            result
        }
    }

    private suspend fun readCache(): TimetableSnapshot {
        if (pendingLogin != null) fail(PocketError.LOGIN_IN_PROGRESS)
        if (cacheBlocked) fail(PocketError.STORAGE)
        return cache.read() ?: fail(PocketError.CACHE_MISSING)
    }

    private suspend fun readIndex(cookies: TimetableCookies, authorization: TimetableAuthorization?, checkCurrent: () -> Unit): IndexResponse {
        val endpoint = SchoolEndpoint.TIMETABLE_INDEX
        val response = authorizedRequest(authorization, checkCurrent) { http.request(endpoint, cookieHeader = cookies.headerFor(endpoint.path, now())) }
        val updated = cookies.applyResponse(response.setCookies, endpoint.path, now())
        return IndexResponse(TimetableProtocol.index(response.document, now()), updated)
    }

    private suspend fun <T> useSession(block: suspend (Session) -> T): T {
        val active = state.withLock {
            if (pendingLogin != null) fail(PocketError.LOGIN_IN_PROGRESS)
            session ?: fail(PocketError.AUTH_REQUIRED)
        }
        return requests.withLock {
            state.withLock { checkSession(active) }
            try {
                block(active)
            } catch (failure: PocketFailure) {
                state.withLock {
                    checkSession(active)
                    if (failure.error == PocketError.AUTH_REQUIRED) session = null
                }
                throw failure
            }
        }
    }

    private fun checkAttempt(login: TimetableLogin) {
        if (pendingLogin !== login) fail(PocketError.SUPERSEDED)
        checkAuthorization(login.authorization)
    }

    private fun checkSession(active: Session) {
        if (session !== active) fail(PocketError.SUPERSEDED)
        try { checkAuthorization(active.authorization) } catch (_: PocketFailure) {
            session = null
            fail(PocketError.AUTH_REQUIRED)
        }
    }

    private fun checkAuthorization(authorization: TimetableAuthorization?) = runAuthorized(authorization) {}

    private fun runAuthorized(authorization: TimetableAuthorization?, action: () -> Unit) {
        if (authorization == null) action() else authorization.run(action)
    }

    private suspend fun <T> authorizedRequest(
        authorization: TimetableAuthorization?,
        checkCurrent: () -> Unit,
        action: suspend () -> T,
    ): T = coroutineScope {
        val request = async(start = CoroutineStart.LAZY) { action() }
        try {
            state.withLock {
                checkCurrent()
                runAuthorized(authorization) {
                    authorization?.bind(request)
                    activeRequest = request
                    request.start()
                }
            }
            request.await()
        } catch (cancelled: CancellationException) {
            currentCoroutineContext().ensureActive()
            state.withLock { checkCurrent() }
            throw cancelled
        } finally {
            request.cancel()
            withContext(NonCancellable) {
                state.withLock { if (activeRequest === request) activeRequest = null }
            }
        }
    }

    private fun validateWeekRequest(year: String, term: String, week: Int) {
        if (year.isBlank() || year.length > 40 || term.isBlank() || term.length > 20 || week !in 1..MAX_TEACHING_WEEKS) {
            fail(PocketError.INVALID_INPUT)
        }
    }

    private fun now(): Long = clock.now().toEpochMilliseconds()

    private class Session(var cookies: TimetableCookies, val authorization: TimetableAuthorization?)

    private class IndexResponse(val value: TimetableIndex, val cookies: TimetableCookies)
}
