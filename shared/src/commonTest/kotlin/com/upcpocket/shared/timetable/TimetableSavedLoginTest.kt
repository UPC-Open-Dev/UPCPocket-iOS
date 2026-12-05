package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.TERM
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TIMETABLE_WEEK_FIXTURE
import com.upcpocket.shared.TestTimetableCache
import com.upcpocket.shared.YEAR
import com.upcpocket.shared.testClock
import com.upcpocket.shared.withSchoolMock
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.content.OutgoingContent
import io.ktor.http.headersOf
import io.ktor.http.parseQueryString
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class TimetableSavedLoginTest {
    @Test
    fun regularLoginFetchesIndexAndOneWeekWithSeparateCookies() = runTest {
        var calls = 0
        var authorized = true
        withSchoolMock(handler = { request ->
            when (++calls) {
                1 -> {
                    assertEquals(HttpMethod.Get, request.method)
                    assertEquals("cas.upc.edu.cn", request.url.host)
                    assertNull(request.headers[HttpHeaders.Cookie])
                    respond(
                        passwordForm,
                        headers = headersOf(HttpHeaders.SetCookie, listOf(
                            "cas=fixture; Path=/cas; Secure",
                            "wide=fixture; Domain=.upc.edu.cn; Path=/",
                        )),
                    )
                }
                2 -> {
                    assertEquals(HttpMethod.Post, request.method)
                    assertEquals("cas.upc.edu.cn", request.url.host)
                    assertEquals("/cas/login", request.url.encodedPath)
                    assertEquals("cas=fixture", request.headers[HttpHeaders.Cookie])
                    val body = request.body as OutgoingContent.ByteArrayContent
                    val fields = parseQueryString(body.bytes().decodeToString(), decode = true)
                    assertEquals("fixture-user", fields["username"])
                    assertEquals("fixture-password", fields["password"])
                    assertEquals("username_password", fields["type"])
                    assertEquals("s1fixture", fields["execution"])
                    assertEquals("submit", fields["_eventId"])
                    respond("", HttpStatusCode.SeeOther, headersOf(HttpHeaders.Location, callbackUrl))
                }
                3 -> {
                    assertEquals(HttpMethod.Get, request.method)
                    assertEquals("app.upc.edu.cn", request.url.host)
                    assertEquals("/a_upc/api/cas/login", request.url.encodedPath)
                    assertNull(request.headers[HttpHeaders.Cookie])
                    respond("", HttpStatusCode.Found, headersOf(
                        HttpHeaders.Location to listOf("/site/weekschedule/index"),
                        HttpHeaders.SetCookie to listOf("app=fixture; Path=/; Secure", "landing=only; Path=/site"),
                    ))
                }
                4 -> {
                    assertEquals("/site/weekschedule/index", request.url.encodedPath)
                    assertEquals("landing=only; app=fixture", request.headers[HttpHeaders.Cookie])
                    respond("")
                }
                5 -> {
                    assertEquals("/timetable/wap/default/get-index", request.url.encodedPath)
                    assertEquals("app=fixture", request.headers[HttpHeaders.Cookie])
                    assertEquals("application/json, text/plain, */*", request.headers[HttpHeaders.Accept])
                    respond(TIMETABLE_INDEX_FIXTURE)
                }
                6 -> {
                    assertEquals(HttpMethod.Post, request.method)
                    assertEquals("/timetable/wap/default/get-datatmp", request.url.encodedPath)
                    assertEquals("app=fixture", request.headers[HttpHeaders.Cookie])
                    respond(TIMETABLE_WEEK_FIXTURE)
                }
                else -> error("Unexpected request")
            }
        }) { http ->
            val cache = TestTimetableCache()
            val repository = TimetableRepository(http, cache, testClock)
            val login = repository.beginLogin()
            val index = assertNotNull(repository.completeSavedLogin(login, "fixture-user", "fixture-password", TimetableAuthorization { action -> if (authorized) action(); authorized }).value)
            assertEquals(1, index.currentWeek)
            assertEquals(5, calls)
            val week = assertNotNull(repository.syncWeek(YEAR, TERM, 1).value)
            assertEquals(7, week.dates.size)
            assertEquals(week, repository.cachedWeek(YEAR, TERM, 1).value)
            authorized = false
            assertEquals(PocketError.AUTH_REQUIRED, repository.syncWeek(YEAR, TERM, 1).error)
            assertEquals(6, calls)
        }
    }

    @Test
    fun challengeNeverSubmitsPasswordAndKeepsWebAttempt() = runTest {
        var calls = 0
        withSchoolMock(handler = { request ->
            when (++calls) {
                1 -> {
                    assertEquals(HttpMethod.Get, request.method)
                    respond(passwordForm.replace("</form>", """<input type="text" name="captcha"></form>"""))
                }
                2 -> {
                    assertEquals("/timetable/wap/default/get-index", request.url.encodedPath)
                    respond(TIMETABLE_INDEX_FIXTURE)
                }
                else -> error("Unexpected request")
            }
        }) { http ->
            val repository = TimetableRepository(http, TestTimetableCache(), testClock)
            val login = repository.beginLogin()
            repeat(2) {
                assertEquals(PocketError.AUTH_REQUIRED, repository.completeSavedLogin(login, "fixture-user", "fixture-password", TimetableAuthorization { action -> action(); true }).error)
            }
            assertEquals(1, calls)
            assertNotNull(repository.completeLogin(login, landingUrl, listOf(
                TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE),
            )).value)
            assertEquals(2, calls)
        }
    }

    @Test
    fun activeMetadataFallsBackWithoutPasswordPostAndRetainsAttempt() = runTest {
        for (meta in listOf(
            "<meta http-equiv='refresh' content='0;url=/cas/step-two'>",
            "<meta http-equiv=refresh content='0;url=/cas/step-two'>",
        )) {
            var calls = 0
            withSchoolMock(handler = { request ->
                assertEquals(HttpMethod.Get, request.method)
                when (++calls) {
                    1 -> respond("<html><head>$meta</head><body>$passwordForm</body></html>")
                    2 -> {
                        assertEquals("/timetable/wap/default/get-index", request.url.encodedPath)
                        respond(TIMETABLE_INDEX_FIXTURE)
                    }
                    else -> error("Unexpected request")
                }
            }) { http ->
                val repository = TimetableRepository(http, TestTimetableCache(), testClock)
                val login = repository.beginLogin()
                val gate = TimetableAuthorization { action -> action(); true }
                assertEquals(PocketError.AUTH_REQUIRED, repository.completeSavedLogin(login, "fixture-user", "fixture-password", gate).error)
                assertEquals(1, calls)
                val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
                assertNotNull(repository.completeAuthorizedLogin(login, landingUrl, cookies, gate).value)
                assertEquals(2, calls)
            }
        }
    }

    @Test
    fun doesNotFollowOffSiteRedirectOrForwardPost() = runTest {
        for (status in listOf(HttpStatusCode.Found, HttpStatusCode.TemporaryRedirect)) {
            var calls = 0
            withSchoolMock(handler = {
                when (++calls) {
                    1 -> respond(passwordForm)
                    2 -> respond("", status, headersOf(HttpHeaders.Location, "https://fixture.invalid/"))
                    else -> error("Unexpected request")
                }
            }) { http ->
                val cache = TestTimetableCache()
                val repository = TimetableRepository(http, cache, testClock)
                val expected = if (status == HttpStatusCode.Found) PocketError.PROTOCOL else PocketError.AUTH_REQUIRED
                assertEquals(expected, repository.completeSavedLogin(repository.beginLogin(), "fixture-user", "fixture-password", TimetableAuthorization { action -> action(); true }).error)
                assertEquals(2, calls)
                assertNull(cache.read())
            }
        }
    }

    @Test
    fun revokedDuringFormReadDoesNotSubmitPassword() = runTest {
        val waiting = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var authorized = true
        var calls = 0
        withSchoolMock(handler = {
            check(++calls == 1)
            waiting.complete(Unit)
            release.await()
            respond(passwordForm)
        }) { http ->
            val cache = TestTimetableCache()
            val repository = TimetableRepository(http, cache, testClock)
            val login = repository.beginLogin()
            val pending = async { repository.completeSavedLogin(login, "fixture-user", "fixture-password", TimetableAuthorization { action -> if (authorized) action(); authorized }) }
            waiting.await()
            authorized = false
            release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(1, calls)
            assertNull(cache.read())
        }
    }

    @Test
    fun revokedDuringIndexReadDoesNotCommit() = runTest {
        val waiting = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var authorized = true
        var calls = 0
        withSchoolMock(handler = {
            when (++calls) {
                1 -> respond(passwordForm)
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callbackUrl))
                3 -> respond("", headers = headersOf(HttpHeaders.SetCookie, "app=fixture; Path=/"))
                4 -> {
                    waiting.complete(Unit)
                    release.await()
                    respond(TIMETABLE_INDEX_FIXTURE)
                }
                else -> error("Unexpected request")
            }
        }) { http ->
            val cache = TestTimetableCache()
            val repository = TimetableRepository(http, cache, testClock)
            val login = repository.beginLogin()
            val pending = async { repository.completeSavedLogin(login, "fixture-user", "fixture-password", TimetableAuthorization { action -> if (authorized) action(); authorized }) }
            waiting.await()
            authorized = false
            release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertNull(cache.read())
        }
    }

    @Test
    fun webLoginRevokedDuringIndexKeepsOldSnapshotAndNoSession() = runTest {
        val waiting = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        var authorized = true
        withSchoolMock(handler = {
            calls++
            if (calls == 2) { waiting.complete(Unit); release.await() }
            respond(TIMETABLE_INDEX_FIXTURE)
        }) { http ->
            val cache = TestTimetableCache()
            val repository = TimetableRepository(http, cache, testClock)
            val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertNotNull(repository.completeLogin(repository.beginLogin(), landingUrl, cookies).value)
            val old = cache.read()
            val gate = TimetableAuthorization { action -> if (authorized) action(); authorized }
            val pending = async { repository.completeAuthorizedLogin(repository.beginLogin(), landingUrl, cookies, gate) }
            waiting.await()
            authorized = false
            release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(old, cache.read())
            assertEquals(PocketError.LOGIN_IN_PROGRESS, repository.syncWeek(YEAR, TERM, 1).error)
            assertEquals(2, calls)
        }
    }

    @Test
    fun revokedImmediatelyBeforeCommitPreservesOldSnapshot() = runTest {
        var authorized = true
        withSchoolMock(handler = { respond(TIMETABLE_INDEX_FIXTURE) }) { http ->
            val cache = TestTimetableCache()
            val repository = TimetableRepository(http, cache, testClock)
            val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertNotNull(repository.completeLogin(repository.beginLogin(), landingUrl, cookies).value)
            val old = cache.read()
            cache.beforeCommit = { authorized = false }
            val gate = TimetableAuthorization { action -> if (authorized) action(); authorized }
            assertEquals(PocketError.SUPERSEDED, repository.completeAuthorizedLogin(repository.beginLogin(), landingUrl, cookies, gate).error)
            assertEquals(old, cache.read())
        }
    }

    @Test
    fun deniedEntryPageNeverPostsPassword() = runTest {
        for (status in listOf(HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden)) {
            var calls = 0
            withSchoolMock(handler = { calls++; respond(passwordForm, status) }) { http ->
                val repository = TimetableRepository(http, TestTimetableCache(), testClock)
                val login = repository.beginLogin()
                assertEquals(PocketError.AUTH_REQUIRED, repository.completeSavedLogin(login, "fixture-user", "fixture-password", TimetableAuthorization { action -> action(); true }).error)
                assertEquals(1, calls)
                assertEquals(PocketError.INVALID_INPUT, repository.completeLogin(login, "https://fixture.invalid/", emptyList()).error)
            }
        }
    }

    @Test
    fun authorizationRejectsAtRequestStartWithoutSending() = runTest {
        var checks = 0
        var calls = 0
        withSchoolMock(handler = { calls++; respond(TIMETABLE_INDEX_FIXTURE) }) { http ->
            val repository = TimetableRepository(http, TestTimetableCache(), testClock)
            val gate = TimetableAuthorization { action ->
                checks++
                if (checks < 3) { action(); true } else false
            }
            val cookies = listOf(TimetableWebCookie("app", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertEquals(PocketError.SUPERSEDED, repository.completeAuthorizedLogin(repository.beginLogin(), landingUrl, cookies, gate).error)
            assertEquals(0, calls)
        }
    }

    @Test
    fun actionExceptionDoesNotEscapeAuthorizationCallback() {
        var returned = false
        val gate = TimetableAuthorization { action -> action(); returned = true; true }
        assertFailsWith<IllegalStateException> { gate.run { error("fixture") } }
        assertEquals(true, returned)
    }

    companion object {
        private const val landingUrl = "https://app.upc.edu.cn/site/weekschedule/index"
        private const val callbackUrl = "https://app.upc.edu.cn/a_upc/api/cas/login?ticket=ST-fixture"
        private val passwordForm = """<form method="post">
            <input type="text" name="username">
            <input type="password" name="password">
            <input type="hidden" name="type" value="username_password">
            <input type="hidden" name="_eventId" value="submit">
            <input type="hidden" name="execution" value="s1fixture">
        </form>"""
    }
}
