package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.StudentIdFormat
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.io.buffered
import kotlinx.io.files.Path
import kotlinx.io.files.SystemFileSystem
import kotlinx.io.files.SystemTemporaryDirectory
import kotlinx.io.readByteArray
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Clock
import kotlin.time.Instant

class CardBalanceTest {
    private class MutableClock(var millis: Long) : Clock {
        override fun now(): Instant = Instant.fromEpochMilliseconds(millis)
    }

    private fun gate() = TimetableAuthorization { action -> action(); true }

    private fun validBody(sno: String = "12345678", db: String = "1234", unsettle: String = "50") =
        """{"retcode":"0","card":[{"sno":"$sno","db_balance":"$db","unsettle_amount":"$unsettle"}]}"""

    @Test fun studentIdFormatMatchesAndroidContract() {
        listOf(
            "12345678", "2099999999", "1234567890123456",
            "S99999999", "Z99999999", "M99999999", "B26999999",
            "BZ99999999", "TS999999999", "BY9999999999",
        ).forEach { assertTrue(StudentIdFormat.isValid(it), it) }

        listOf(
            "1234567", "12345678901234567", "S9999999", "s99999999",
            "B2699999", "B269999999", "b26999999", "B2699999X",
            "B２６９９９９９９", "XB26999999", "BZ9999999", "BZ999999999",
            "bz99999999", "BZ9999999X", "BZ９９９９９９９９",
            "TS99999999", "BY999999999", "S99999999X", "TS999999999X", "１２３４５６７８",
        ).forEach { assertFalse(StudentIdFormat.isValid(it), it) }
    }

    @Test fun refreshSavesSnapshotFormatsCentsAndDedupesHistory() = runTest {
        val clock = MutableClock(1_000_000_000L)
        val store = InMemoryCardBalanceStore()
        var call = 0
        val engine = MockEngine {
            when (++call) {
                1 -> respond(validBody(db = "1234", unsettle = "56"))
                2 -> respond(validBody(db = "1234", unsettle = "56"))
                3 -> respond(validBody(db = "1000", unsettle = "-5"))
                else -> error("unexpected")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = CardBalanceRepository(store, CardBalanceClient(client), clock)
            val first = assertNotNull(repo.refresh("v1", "12345678", gate()).value)
            val snap1 = assertNotNull(first.snapshot)
            assertEquals("12.34", snap1.balanceText)
            assertEquals("0.56", snap1.transitionText)
            assertEquals("12.90", snap1.totalBalanceText)
            assertEquals(1, first.history.size)

            // Same values within 30 minutes dedupes the latest sample timestamp.
            clock.millis += 10 * 60 * 1000L
            val second = assertNotNull(repo.refresh("v1", "12345678", gate()).value)
            assertEquals(1, second.history.size)
            assertEquals(clock.millis, second.history.single().fetchedAtEpochMillis)

            // Changed value appends a second point, including negative cents formatting.
            clock.millis += 5 * 60 * 1000L
            val third = assertNotNull(repo.refresh("v1", "12345678", gate()).value)
            assertEquals(2, third.history.size)
            assertEquals("9.95", third.snapshot?.totalBalanceText)
            assertEquals("-0.05", third.snapshot?.transitionText)

            // Owner isolation: different accountVersion or studentId sees empty state.
            val other = assertNotNull(repo.cached("v2", "12345678").value)
            assertNull(other.snapshot)
            assertTrue(other.history.isEmpty())
        } finally { client.close(); engine.close() }
    }

    @Test fun rejectsBadPayloadsAndPreservesPreviousCache() = runTest {
        val clock = MutableClock(1_000_000_000L)
        val store = InMemoryCardBalanceStore()
        var nextBody = validBody()
        var nextStatus = HttpStatusCode.OK
        val engine = MockEngine { respond(nextBody, nextStatus) }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = CardBalanceRepository(store, CardBalanceClient(client), clock)
            assertNotNull(repo.refresh("v1", "12345678", gate()).value?.snapshot)

            for (bad in listOf(
                """{"retcode":"1","card":[{"sno":"12345678","db_balance":"100","unsettle_amount":"0"}]}""",
                """{"retcode":"0","card":[{"sno":"87654321","db_balance":"100","unsettle_amount":"0"}]}""",
                """{"retcode":"0","card":[{"sno":"12345678","db_balance":"100","unsettle_amount":"0"},{"sno":"12345678","db_balance":"100","unsettle_amount":"0"}]}""",
                """{"retcode":"0","card":[{"sno":"12345678","db_balance":"12.34","unsettle_amount":"0"}]}""",
                """not-json""",
            )) {
                nextBody = bad
                assertEquals(PocketError.PROTOCOL, repo.refresh("v1", "12345678", gate()).error)
            }

            nextStatus = HttpStatusCode.InternalServerError
            assertEquals(PocketError.UPSTREAM, repo.refresh("v1", "12345678", gate()).error)
            assertEquals("12.84", repo.cached("v1", "12345678").value?.snapshot?.totalBalanceText)
        } finally { client.close(); engine.close() }
    }

    @Test fun revocationMidFlightPreventsPersistence() = runTest {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val engine = MockEngine {
            entered.complete(Unit)
            release.await()
            respond(validBody())
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        val store = InMemoryCardBalanceStore()
        try {
            val repo = CardBalanceRepository(store, CardBalanceClient(client), MutableClock(1_000_000_000L))
            val authorization = gate()
            val task = async { repo.refresh("v1", "12345678", authorization) }
            entered.await()
            authorization.revoke()
            release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, task.await().error)
            assertNull(repo.cached("v1", "12345678").value?.snapshot)
        } finally { client.close(); engine.close() }
    }

    @Test fun clearPendingLatchFailsClosedAndHistoryCapsAt500() = runTest {
        val store = InMemoryCardBalanceStore()
        for (i in 1..505) {
            store.save(CardBalanceSnapshot("v1", "12345678", i.toLong(), 0L, i.toLong() * 3_600_000L))
        }
        val state = store.read("v1", "12345678")
        assertEquals(500, state.history.size)
        assertEquals(6L, state.history.first().balanceCents)
        assertEquals(505L, state.history.last().balanceCents)

        store.clearPending = true
        val repo = CardBalanceRepository(store, CardBalanceClient(HttpClient(MockEngine { respond("") })), MutableClock(1000L))
        assertEquals(PocketError.STORAGE, repo.cached("v1", "12345678").error)
        assertEquals(true, repo.clear().value)
        assertNull(repo.cached("v1", "12345678").value?.snapshot)
    }

    @Test fun fileStorePersistsIsolatesOwnersAndClearsAtomically() = runTest {
        val dir = Path(SystemTemporaryDirectory, "upcpocket-cardbalance-${Random.nextInt(100000, 999999)}")
        val store = FileCardBalanceStore(dir)
        try {
            val saved = store.save(CardBalanceSnapshot("v1", "12345678", 2500L, 100L, 2_000_000_000L))
            assertEquals("26.00", saved.snapshot?.totalBalanceText)
            assertEquals(1, saved.history.size)

            // Single-file atomic v2 store never writes raw studentId on disk.
            val v2File = Path(dir, "card-balance-state-v2.json")
            assertTrue(SystemFileSystem.exists(v2File))
            assertFalse(SystemFileSystem.exists(Path(dir, "card-balance-v1.json")))
            assertFalse(SystemFileSystem.exists(Path(dir, "card-balance-history-v1.json")))
            val rawV2 = SystemFileSystem.source(v2File).buffered().use { it.readByteArray().decodeToString() }
            assertFalse(rawV2.contains("12345678"), "Raw studentId must not be persisted on disk")
            assertTrue(rawV2.contains(cardBalanceOwnerDigest("v1", "12345678")))

            val reloaded = store.read("v1", "12345678")
            assertEquals("26.00", reloaded.snapshot?.totalBalanceText)
            assertEquals(1, reloaded.history.size)

            val wrongVersion = store.read("v2", "12345678")
            assertNull(wrongVersion.snapshot)
            assertTrue(wrongVersion.history.isEmpty())

            val wrongStudent = store.read("v1", "87654321")
            assertNull(wrongStudent.snapshot)
            assertTrue(wrongStudent.history.isEmpty())

            store.clear()
            assertFalse(SystemFileSystem.exists(v2File))
            val afterClear = store.read("v1", "12345678")
            assertNull(afterClear.snapshot)
            assertTrue(afterClear.history.isEmpty())
        } finally {
            runCatching { store.clear() }
            runCatching { SystemFileSystem.delete(dir, mustExist = false) }
        }
    }

    @Test fun fileStoreMigratesLegacyV1AndCleansOldFiles() = runTest {
        val dir = Path(SystemTemporaryDirectory, "upcpocket-cardbalance-v1-${Random.nextInt(100000, 999999)}")
        val store = FileCardBalanceStore(dir)
        try {
            SystemFileSystem.createDirectories(dir)
            val legacySnapshot = """{"format":"upcpocket.card-balance","version":1,"accountVersion":"v1","studentId":"12345678","balanceCents":1500,"transitionCents":200,"fetchedAtEpochMillis":1000000000}"""
            val legacyHistory = """{"format":"upcpocket.card-balance.history","version":1,"accountVersion":"v1","studentId":"12345678","samples":[{"fetchedAtEpochMillis":1000000000,"balanceCents":1500,"transitionCents":200}]}"""
            val legacySnapshotPath = Path(dir, "card-balance-v1.json")
            val legacyHistoryPath = Path(dir, "card-balance-history-v1.json")
            SystemFileSystem.sink(legacySnapshotPath).buffered().use { it.write(legacySnapshot.encodeToByteArray()) }
            SystemFileSystem.sink(legacyHistoryPath).buffered().use { it.write(legacyHistory.encodeToByteArray()) }

            val migratedRead = store.read("v1", "12345678")
            assertEquals("17.00", migratedRead.snapshot?.totalBalanceText)
            assertEquals(1, migratedRead.history.size)

            val saved = store.save(CardBalanceSnapshot("v1", "12345678", 1800L, 100L, 1_003_600_000L))
            assertEquals(2, saved.history.size)
            assertTrue(SystemFileSystem.exists(Path(dir, "card-balance-state-v2.json")))
            assertFalse(SystemFileSystem.exists(legacySnapshotPath))
            assertFalse(SystemFileSystem.exists(legacyHistoryPath))
        } finally {
            runCatching { store.clear() }
            runCatching { SystemFileSystem.delete(dir, mustExist = false) }
        }
    }
}
