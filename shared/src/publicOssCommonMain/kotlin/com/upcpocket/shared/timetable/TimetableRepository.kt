package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class TimetableRepository internal constructor(private val cache: TimetableCache) {
    private val state = Mutex()
    private var cacheBlocked = false

    suspend fun beginLogin(): TimetableLogin = TimetableLogin()

    suspend fun cancelLogin(login: TimetableLogin) = Unit

    suspend fun completeLogin(
        login: TimetableLogin,
        landingUrl: String,
        cookies: List<TimetableWebCookie>,
    ): PocketResult<TimetableIndex> = closedSourceResult()

    suspend fun completeAuthorizedLogin(
        login: TimetableLogin,
        landingUrl: String,
        cookies: List<TimetableWebCookie>,
        authorization: TimetableAuthorization,
    ): PocketResult<TimetableIndex> = closedSourceResult()

    suspend fun completeSavedLogin(
        login: TimetableLogin,
        username: String,
        password: String,
        authorization: TimetableAuthorization,
    ): PocketResult<TimetableIndex> = closedSourceResult()

    /** A nil result indicates that the cached data was cleared. */
    suspend fun signOut(): PocketError? = state.withLock {
        withContext(NonCancellable) {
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
        val campusDate = parseTimetableDate(date) ?: fail(PocketError.INVALID_INPUT)
        state.withLock {
            val snapshot = readCache()
            val matching = snapshot.weeks.filter { campusDate.toString() in it.dates }
            if (matching.isEmpty()) fail(PocketError.CACHE_MISSING)
            if (matching.size == 1) return@withLock matching.single()
            val byTerm = matching.groupBy { it.term.year to it.term.term }
            fun contains(term: TimetableTerm): Boolean {
                val start = parseTimetableDate(term.startDate)?.toEpochDays() ?: fail(PocketError.PROTOCOL)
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

    suspend fun refreshIndex(): PocketResult<TimetableIndex> = closedSourceResult()

    suspend fun syncWeek(year: String, term: String, week: Int): PocketResult<TimetableWeek> = closedSourceResult()

    private suspend fun readCache(): TimetableSnapshot {
        if (cacheBlocked) fail(PocketError.STORAGE)
        return cache.read() ?: fail(PocketError.CACHE_MISSING)
    }

    private fun validateWeekRequest(year: String, term: String, week: Int) {
        if (year.isBlank() || year.length > 40 || term.isBlank() || term.length > 20 || week !in 1..MAX_TEACHING_WEEKS) {
            fail(PocketError.INVALID_INPUT)
        }
    }
}
