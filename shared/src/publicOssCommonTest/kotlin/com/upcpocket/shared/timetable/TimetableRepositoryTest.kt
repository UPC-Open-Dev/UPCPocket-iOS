package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.TestTimetableCache
import com.upcpocket.shared.timetableCacheFixture
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull

class TimetableRepositoryTest {
    @Test
    fun cachedDateCoverageResolvesTermsAndRejectsAmbiguityWithoutNetworkOrWrites() = runTest {
        val cache = TestTimetableCache()
        val repo = TimetableRepository(cache)
        val firstTerm = TimetableTerm("2026-2027", "1", "第一学期", "2026-09-06", 18)
        val secondTerm = TimetableTerm("2026-2027", "2", "第二学期", "2026-09-06", 18)
        val laterTerm = secondTerm.copy(startDate = "2027-02-01")
        val first = TimetableWeek(firstTerm, 1, listOf("2026-09-06", "2026-09-07", "2026-09-08", "2026-09-09", "2026-09-10", "2026-09-11", "2026-09-12"), emptyList(), 1)
        val adjacent = first.copy(week = 2, dates = listOf("2026-09-13", "2026-09-14", "2026-09-15", "2026-09-16", "2026-09-17", "2026-09-18", "2026-09-19"))
        val other = first.copy(term = secondTerm, fetchedAtEpochMillis = 2)
        val index = TimetableIndex(listOf(firstTerm, secondTerm), null, null, 0)
        suspend fun check(snapshot: TimetableSnapshot, expected: TimetableWeek?, error: PocketError? = null) {
            cache.replace(snapshot)
            val result = repo.cachedWeekForDate("2026-09-07")
            assertEquals(expected, result.value)
            assertEquals(error, result.error)
            assertEquals(snapshot, cache.read())
        }
        check(TimetableSnapshot(index, listOf(first, adjacent)), first)
        check(TimetableSnapshot(index, listOf(first, first.copy(week = 2))), null, PocketError.PROTOCOL)
        check(TimetableSnapshot(index, listOf(first, other)), null, PocketError.PROTOCOL)
        check(TimetableSnapshot(index.copy(currentTerm = firstTerm), listOf(first, other)), first)
        check(TimetableSnapshot(index, listOf(first, other.copy(term = laterTerm))), first)
        check(TimetableSnapshot(index, listOf(first.copy(fetchedAtEpochMillis = 2), first)), first.copy(fetchedAtEpochMillis = 2))
        check(TimetableSnapshot(index, listOf(first, first.copy(dates = first.dates.reversed()))), null, PocketError.PROTOCOL)
        assertEquals(PocketError.CACHE_MISSING, repo.cachedWeekForDate("2026-10-01").error)
    }

    @Test
    fun onlineCallsFailWithoutReplacingCacheAndSignOutStillClearsIt() = runTest {
        val cache = TestTimetableCache()
        val snapshot = timetableCacheFixture()
        cache.replace(snapshot)
        val repo = TimetableRepository(cache)
        val attempt = repo.beginLogin()
        val authorization = TimetableAuthorization { error("Closed interface requested authorization") }

        assertEquals("", attempt.loginUrl)
        assertFalse(attempt.allowsNavigation("https://example.invalid"))
        assertFalse(attempt.isLandingPage("https://example.invalid"))
        val results = listOf(
            repo.completeLogin(attempt, "", emptyList()),
            repo.completeAuthorizedLogin(attempt, "", emptyList(), authorization),
            repo.completeSavedLogin(attempt, "example", "example", authorization),
            repo.refreshIndex(),
            repo.syncWeek("2026-2027", "1", 1),
        )
        for (result in results) {
            assertEquals(PocketError.CLOSED_SOURCE, result.error)
            assertNull(result.value)
        }

        assertEquals(snapshot.index, repo.cachedIndex().value)
        assertEquals(snapshot.weeks.single(), repo.cachedWeek("2026-2027", "1", 1).value)
        assertNull(repo.signOut())
        assertEquals(PocketError.CACHE_MISSING, repo.cachedIndex().error)
    }
}
