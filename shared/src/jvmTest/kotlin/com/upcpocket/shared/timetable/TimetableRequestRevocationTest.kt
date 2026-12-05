package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.TERM
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TestTimetableCache
import com.upcpocket.shared.YEAR
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.testClock
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockEngineConfig
import io.ktor.client.engine.mock.respond
import io.ktor.client.utils.HttpRequestIsReadyForSending
import io.ktor.http.HttpMethod
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.coroutines.CoroutineContext
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class TimetableRequestRevocationTest {
    private class PausedDispatcher : CoroutineDispatcher() {
        var paused = false
        private val queue = ConcurrentLinkedQueue<Runnable>()
        override fun dispatch(context: CoroutineContext, block: Runnable) {
            if (paused) queue.add(block) else block.run()
        }
        fun hasQueued() = queue.isNotEmpty()
        fun release() {
            paused = false
            while (true) (queue.poll() ?: break).run()
        }
    }

    @Test
    fun revokedQueuedPasswordPostNeverReachesEngine() = runTest {
        val dispatcher = PausedDispatcher()
        var calls = 0
        var postReady = false
        val engine = MockEngine(MockEngineConfig().apply {
            this.dispatcher = dispatcher
            addHandler { request ->
                calls++
                assertEquals(HttpMethod.Get, request.method)
                respond("""<form method="post">
                    <input type="text" name="username">
                    <input type="password" name="password">
                    <input type="hidden" name="type" value="username_password">
                    <input type="hidden" name="_eventId" value="submit">
                    <input type="hidden" name="execution" value="s1fixture">
                </form>""")
            }
        })
        val client = HttpClient(engine) { configureSchoolHttp() }
        client.monitor.subscribe(HttpRequestIsReadyForSending) { request ->
            if (request.method == HttpMethod.Post) {
                postReady = true
                dispatcher.paused = true
            }
        }
        try {
            val cache = TestTimetableCache()
            val repository = TimetableRepository(SchoolHttp(client), cache, testClock)
            val login = repository.beginLogin()
            val gate = TimetableAuthorization { action -> action(); true }
            val pending = async { repository.completeSavedLogin(login, "fixture-user", "fixture-password", gate) }
            runCurrent()
            assertTrue(postReady)
            assertEquals(1, calls)
            assertTrue(dispatcher.hasQueued())
            gate.revoke()
            dispatcher.release()
            runCurrent()
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(1, calls)
            assertNull(cache.read())
        } finally { client.close(); engine.close() }
    }

    @Test
    fun replacingOrCancellingLoginCancelsQueuedRequestAndPreservesSnapshot() = runTest {
        for (replace in listOf(false, true)) {
            val dispatcher = PausedDispatcher()
            var calls = 0
            val engine = MockEngine(MockEngineConfig().apply {
                this.dispatcher = dispatcher
                addHandler { calls++; respond(TIMETABLE_INDEX_FIXTURE) }
            })
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val cache = TestTimetableCache()
                val repository = TimetableRepository(SchoolHttp(client), cache, testClock)
                val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
                assertNotNull(repository.completeLogin(repository.beginLogin(), "https://app.upc.edu.cn/site/weekschedule/index", cookies).value)
                val old = cache.read()
                val login = repository.beginLogin()
                dispatcher.paused = true
                val gate = TimetableAuthorization { action -> action(); true }
                val pending = async { repository.completeSavedLogin(login, "fixture-user", "fixture-password", gate) }
                runCurrent()
                assertTrue(dispatcher.hasQueued())
                if (replace) repository.beginLogin() else repository.cancelLogin(login)
                dispatcher.release()
                runCurrent()
                assertEquals(PocketError.SUPERSEDED, pending.await().error)
                assertEquals(1, calls)
                assertEquals(old, cache.read())
            } finally { client.close(); engine.close() }
        }
    }

    @Test
    fun signOutCancelsQueuedBusinessRequestAndClearsCache() = runTest {
        val dispatcher = PausedDispatcher()
        var calls = 0
        val engine = MockEngine(MockEngineConfig().apply {
            this.dispatcher = dispatcher
            addHandler { calls++; respond(TIMETABLE_INDEX_FIXTURE) }
        })
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val cache = TestTimetableCache()
            val repository = TimetableRepository(SchoolHttp(client), cache, testClock)
            val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertNotNull(repository.completeLogin(repository.beginLogin(), "https://app.upc.edu.cn/site/weekschedule/index", cookies).value)
            assertEquals(1, calls)
            dispatcher.paused = true
            val pending = async { repository.syncWeek(YEAR, TERM, 1) }
            runCurrent()
            assertTrue(dispatcher.hasQueued())
            assertNull(repository.signOut())
            dispatcher.release()
            runCurrent()
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(1, calls)
            assertNull(cache.read())
        } finally { client.close(); engine.close() }
    }
}
