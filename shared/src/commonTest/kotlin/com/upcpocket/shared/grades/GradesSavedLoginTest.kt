package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.CasCookie
import com.upcpocket.shared.network.CasBusinessCookies
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.network.parseLoginUrl
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlin.time.Clock

class GradesSavedLoginTest {
    private val form = """<form method="post"><input name="username"><input type="password" name="password">
        <input name="type" value="username_password"><input name="execution" value="e1s1">
        <input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
    private val index = """{"e":0,"d":{"params":{"year":"fixture","xq":"1"},"terms":[{"year":"fixture","term":"1"}]}}"""
    private val callback = "https://app.upc.edu.cn/a_upc/api/cas/login?ticket=ST-fixture&redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fscore%2Findex"
    private fun gate() = TimetableAuthorization { action -> action(); true }

    @Test fun savedLoginOnePostThenIndexAndTerm() = runTest {
        val calls = mutableListOf<String>()
        val engine = MockEngine { request ->
            calls += "${request.method.value} ${request.url.encodedPath}"
            when (calls.size) {
                1 -> respond(form, headers = headersOf(HttpHeaders.SetCookie, "cas=fixture; Path=/cas"))
                2 -> { assertEquals("cas=fixture", request.headers[HttpHeaders.Cookie]); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback)) }
                3 -> { assertEquals(null, request.headers[HttpHeaders.Cookie]); respond("", headers = headersOf(HttpHeaders.SetCookie, "grades=fixture; Path=/")) }
                4 -> { assertEquals("grades=fixture", request.headers[HttpHeaders.Cookie]); respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json")) }
                5 -> respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            val login = repo.beginLogin()
            val authorization = gate()
            assertNotNull(repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization).value)
            val lateCookies = listOf(GradesWebCookie("late", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertEquals(PocketError.SUPERSEDED, repo.completeAuthorizedLogin(login, "https://app.upc.edu.cn/site/score/index", lateCookies, authorization).error)
            assertEquals(4, calls.size)
            assertNotNull(repo.syncTerms(login).value)
            assertEquals(listOf("GET /cas/login", "POST /cas/login", "GET /a_upc/api/cas/login", "GET /score/wap/default/get-index", "POST /score/wap/default/get-data"), calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun crossServiceAndChallengeDoNotPost() = runTest {
        val wrong = CasService.TIMETABLE.loginUrl.replace("&", "&amp;")
        for (body in listOf(form.replace("<form method=\"post\"", "<form method=\"post\" action=\"$wrong\""), form + "<div>验证码</div>")) {
            var calls = 0
            val engine = MockEngine { request -> calls++; assertEquals(HttpMethod.Get, request.method); respond(body) }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = GradesRepository(GradesHttp(client), Clock.System)
                assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate()).error)
                assertEquals(1, calls)
            } finally { client.close(); engine.close() }
        }
        val grades = parseLoginUrl(CasService.GRADES.loginUrl)!!
        assertTrue(CasService.GRADES.isLogin(grades))
        assertFalse(CasService.TIMETABLE.isLogin(grades))
        assertFalse(CasService.ESTATION_PERSONAL.isLogin(grades))
        assertTrue(CasService.ESTATION_PERSONAL.isLogin(parseLoginUrl(CasService.ESTATION_PERSONAL.loginUrl)!!))
        assertTrue(CasService.TIMETABLE.isLogin(parseLoginUrl(CasService.TIMETABLE.loginUrl)!!))
        val stationCallback = parseLoginUrl("https://service.upc.edu.cn/site/login/cas-login?ticket=ST-fixture&redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fv2%2Fsite%2Findex")!!
        assertTrue(CasService.ESTATION_PERSONAL.isCallback(stationCallback))
        assertFalse(CasService.GRADES.isCallback(stationCallback))
        assertFalse(CasService.GRADES.isCallback(parseLoginUrl(callback.replace("score%2Findex", "weekschedule%2Findex"))!!))
    }

    @Test fun officialInteractiveRedirectFallsBackOnSameAttempt() = runTest {
        val interaction = CasService.GRADES.loginUrl.replaceFirst("/cas/login?", "/cas/challenge?")
        val wrongService = CasService.TIMETABLE.loginUrl.replaceFirst("/cas/login?", "/cas/challenge?")
        val otherHost = interaction.replace("cas.upc.edu.cn", "fixture.invalid")
        for (afterCallback in listOf(false, true)) {
            for (destination in listOf(interaction, wrongService, otherHost)) {
                var calls = 0
                var posts = 0
                val engine = MockEngine { request ->
                    calls++
                    if (request.method == HttpMethod.Post) posts++
                    when {
                        calls == 1 -> respond(form)
                        calls == 2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, if (afterCallback) callback else destination))
                        afterCallback && calls == 3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, destination))
                        destination == interaction -> respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
                        else -> error("Unexpected fetch after rejected redirect")
                    }
                }
                val client = HttpClient(engine) { configureSchoolHttp() }
                try {
                    val repo = GradesRepository(GradesHttp(client), Clock.System)
                    val login = repo.beginLogin()
                    val authorization = gate()
                    val result = repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization)
                    val expected = if (destination == interaction) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL
                    val kind = if (destination == interaction) "same-service" else if (destination == wrongService) "wrong-service" else "wrong-host"
                    assertEquals(expected, result.error, "afterCallback=$afterCallback destination=$kind calls=$calls posts=$posts")
                    assertEquals(1, posts)
                    if (destination == interaction) {
                        assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization).error)
                        val cookies = listOf(GradesWebCookie("grades", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
                        assertNotNull(repo.completeAuthorizedLogin(login, "https://app.upc.edu.cn/site/score/index", cookies, authorization).value)
                        assertEquals(1, posts)
                    }
                } finally { client.close(); engine.close() }
            }
        }
    }

    @Test fun casCookieStringIsRedacted() {
        val value = CasCookie("fixture-name", "fixture-secret", "app.upc.edu.cn", "/", Long.MAX_VALUE).toString()
        assertEquals("CasCookie([redacted])", value)
        assertFalse(value.contains("fixture-secret"))
    }

    @Test fun gradeCookiesRotateOnlyWithinThisAttempt() = runTest {
        var calls = 0
        val twoTerms = """{"e":0,"d":{"terms":[{"year":"fixture","term":"1"},{"year":"fixture","term":"2"}]}}"""
        val engine = MockEngine { request ->
            when (++calls) {
                1 -> respond(twoTerms, headers = headersOf(HttpHeaders.ContentType to listOf("application/json"), HttpHeaders.SetCookie to listOf("grades=rotated; Path=/")))
                2 -> { assertEquals("grades=rotated", request.headers[HttpHeaders.Cookie]); respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.SetCookie, "grades=next; Path=/")) }
                3 -> { assertEquals("grades=next", request.headers[HttpHeaders.Cookie]); respond("""{"e":0,"d":{"list":[]}}""") }
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            val login = repo.beginLogin()
            val cookies = listOf(GradesWebCookie("grades", "first", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertNotNull(repo.completeAuthorizedLogin(login, "https://app.upc.edu.cn/site/score/index", cookies, gate()).value)
            assertNotNull(repo.syncTerms(login).value)
            assertEquals(3, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun gradeRejectsTimetableCallbackBeforeBusinessGet() = runTest {
        var calls = 0
        val engine = MockEngine { request ->
            when (++calls) {
                1 -> respond(form)
                2 -> { assertEquals(HttpMethod.Post, request.method); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback.replace("score%2Findex", "weekschedule%2Findex"))) }
                else -> error("cross-service callback must not be fetched")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate()).error)
            assertEquals(2, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun deniedPageFallsBackToSameWebAttemptWithoutRetryingPassword() = runTest {
        var calls = 0
        val engine = MockEngine { request ->
            calls++
            assertEquals(HttpMethod.Get, request.method)
            if (calls == 1) respond("", HttpStatusCode.Forbidden)
            else respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            val login = repo.beginLogin()
            val gate = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", gate).error)
            assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", gate).error)
            val cookies = listOf(GradesWebCookie("grades", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
            assertNotNull(repo.completeAuthorizedLogin(login, "https://app.upc.edu.cn/site/score/index", cookies, gate).value)
            assertEquals(2, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun cancellingQueuedAttemptPreventsRequests() = runTest {
        var calls = 0
        val engine = MockEngine { calls++; respond(form) }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            val login = repo.beginLogin()
            login.cancelRequests()
            assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", gate()).error)
            assertEquals(0, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun revokeBeforeFinalReportPreventsDelivery() = runTest {
        for (cancelAttempt in listOf(false, true)) {
            var calls = 0
            var allowed = true
            val engine = MockEngine {
                when (++calls) {
                    1 -> respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
                    2 -> respond("""{"e":0,"d":{"list":[]}}""")
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = GradesRepository(GradesHttp(client), Clock.System)
                val login = repo.beginLogin()
                val gate = TimetableAuthorization { action -> if (allowed) action(); allowed }
                val cookies = listOf(GradesWebCookie("grades", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
                assertNotNull(repo.completeAuthorizedLogin(login, "https://app.upc.edu.cn/site/score/index", cookies, gate).value)
                var checks = 0
                val result = repo.syncTermsWhileCurrent(login) {
                    checks++
                    if (checks == 6) {
                        if (cancelAttempt) login.cancelRequests() else allowed = false
                    }
                    true
                }
                assertEquals(6, checks)
                assertEquals(PocketError.SUPERSEDED, result.error)
                assertEquals(null, result.value)
                assertEquals(2, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun casCookieRetainsAttributesAndRejectsOtherDomains() {
        val initial = CasBusinessCookies(CasService.ESTATION_PERSONAL, emptyList())
        val current = initial.applyResponse(listOf(
            "one=fixture; Path=/; Secure; HttpOnly",
            "two=fixture; Path=/; Domain=service.upc.edu.cn; Secure",
            "bad=fixture; Path=/; Domain=fixture.invalid; Secure",
        ), "/site/login/cas-login", 0)
        assertEquals(2, current.values.size)
        val one = current.values.first { it.name == "one" }
        val two = current.values.first { it.name == "two" }
        assertTrue(one.secure); assertTrue(one.httpOnly); assertTrue(one.hostOnly)
        assertTrue(two.secure); assertFalse(two.httpOnly); assertFalse(two.hostOnly)
        assertEquals("CasCookie([redacted])", one.toString())
    }

    @Test fun revokedIndexCannotCreateSession() = runTest {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val engine = MockEngine {
            when (++calls) {
                1 -> respond(form)
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                3 -> respond("", headers = headersOf(HttpHeaders.SetCookie, "grades=fixture; Path=/"))
                4 -> { entered.complete(Unit); release.await(); respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json")) }
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = GradesRepository(GradesHttp(client), Clock.System)
            val login = repo.beginLogin()
            val gate = gate()
            val pending = async { repo.completeSavedLogin(login, "fixture-user", "fixture-password", gate) }
            entered.await(); gate.revoke(); release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(PocketError.SUPERSEDED, repo.syncTerms(login).error)
            assertEquals(4, calls)
        } finally { client.close(); engine.close() }
    }
}
