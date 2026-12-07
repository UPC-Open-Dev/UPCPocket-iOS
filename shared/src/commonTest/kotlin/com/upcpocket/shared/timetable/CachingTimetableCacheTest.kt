package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TIMETABLE_WEEK_FIXTURE
import com.upcpocket.shared.TestTimetableCache
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class CachingTimetableCacheTest {
    private class CountingCache(private val inner: TestTimetableCache) : TimetableCache {
        var readCalls = 0
        var replaceCalls = 0
        var clearCalls = 0

        override suspend fun read(): TimetableSnapshot? {
            readCalls++
            return inner.read()
        }

        override suspend fun replace(snapshot: TimetableSnapshot, commit: (() -> Unit) -> Unit) {
            replaceCalls++
            inner.replace(snapshot, commit)
        }

        override suspend fun clear() {
            clearCalls++
            inner.clear()
        }
    }

    @Test
    fun cachingCacheServesReadsFromMemoryUpdatesOnReplaceInvalidatesOnFailureAndClears() = runTest {
        val backing = TestTimetableCache()
        val counter = CountingCache(backing)
        val cache = CachingTimetableCache(counter)

        val index = TimetableProtocol.index(Json.parseToJsonElement(TIMETABLE_INDEX_FIXTURE).jsonObject, 100)
        val term = assertNotNull(index.currentTerm)
        val week = TimetableProtocol.week(Json.parseToJsonElement(TIMETABLE_WEEK_FIXTURE).jsonObject, term, 1, 200)
        val snapshot1 = TimetableSnapshot(index, emptyList())
        val snapshot2 = TimetableSnapshot(index, listOf(week))

        // Initial miss is cached
        assertNull(cache.read())
        assertNull(cache.read())
        assertEquals(1, counter.readCalls)

        // Replace updates memory cache directly
        cache.replace(snapshot1)
        assertEquals(snapshot1, cache.read())
        assertEquals(1, counter.readCalls)
        assertEquals(1, counter.replaceCalls)

        // Failed replace invalidates memory cache so next read re-reads delegate
        backing.failReplace = true
        assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { cache.replace(snapshot2) }.error)
        backing.failReplace = false
        assertEquals(snapshot1, cache.read())
        assertEquals(2, counter.readCalls)

        // Clear caches null result without extra delegate reads
        cache.clear()
        assertNull(cache.read())
        assertNull(cache.read())
        assertEquals(2, counter.readCalls)
        assertEquals(1, counter.clearCalls)
    }
}
