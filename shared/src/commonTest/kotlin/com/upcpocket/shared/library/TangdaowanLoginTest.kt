package com.upcpocket.shared.library

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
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

class TangdaowanLoginTest {
    private val form = """<form method="post"><input name="username"><input type="password" name="password">
        <input name="type" value="username_password"><input name="execution" value="e1s1">
        <input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
    private val callback = "https://libspace.upc.edu.cn/remote/static/casAuth/getServiceByVerifyTicket/casLogin?ticket=ST-fixture"
    private fun gate() = TimetableAuthorization { action -> action(); true }

    @Test fun fixedBootstrapOnePasswordPostAndVueToken() = runTest {
        val calls = mutableListOf<String>()
        val engine = MockEngine { req ->
            assertTrue(req.url.fragment.isEmpty())
            calls += "${req.method.value} ${req.url.host}${req.url.encodedPath}"
            when (calls.size) {
                1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location to listOf(CasService.TANGDAOWAN.loginUrl), HttpHeaders.SetCookie to listOf("library=fixture; Path=/")))
                2 -> { assertEquals(null, req.headers[HttpHeaders.Cookie]); respond(form, headers = headersOf(HttpHeaders.SetCookie, "cas=fixture; Path=/cas")) }
                3 -> { assertEquals("cas=fixture", req.headers[HttpHeaders.Cookie]); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback)) }
                4 -> { assertEquals("library=fixture", req.headers[HttpHeaders.Cookie]); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/libseat/#/login?token=fixture-token")) }
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val authorization = gate()
            val token = assertNotNull(repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization).value)
            assertEquals("fixture-token", token.takeIfCurrent())
            assertEquals(null, token.takeIfCurrent())
            assertEquals("TangdaowanAppToken([redacted])", token.toString())
            assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization).error)
            assertEquals(listOf("GET libspace.upc.edu.cn/remote/static/sso/login", "GET cas.upc.edu.cn/cas/login", "POST cas.upc.edu.cn/cas/login", "GET libspace.upc.edu.cn/remote/static/casAuth/getServiceByVerifyTicket/casLogin"), calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun tokenCannotBeTakenAfterRevocationCancellationOrEnd() = runTest {
        for (scenario in listOf("revoke", "cancel", "end", "replaced")) {
            var calls = 0
            val engine = MockEngine {
                when (++calls) {
                    1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.TANGDAOWAN.loginUrl))
                    2 -> respond(form)
                    3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                    4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/libseat/#/login?token=fixture-token"))
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
                val login = repo.beginLogin()
                val authorization = gate()
                val token = assertNotNull(repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization).value)
                when (scenario) {
                    "revoke" -> authorization.revoke()
                    "cancel" -> login.cancelRequests()
                    "end" -> repo.end(login)
                    else -> repo.beginLogin()
                }
                assertEquals(null, token.takeIfCurrent(), scenario)
                assertEquals(null, token.takeIfCurrent(), scenario)
                assertEquals(4, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun twoConcurrentClaimsCanOnlyReceiveOneToken() = runTest {
        val login = TangdaowanLogin()
        val authorization = gate()
        login.bindAuthorization(authorization)
        val token = TangdaowanAppToken("fixture-token", login, authorization)
        val first = async { token.takeIfCurrent() }
        val second = async { token.takeIfCurrent() }
        assertEquals(listOf("fixture-token", null), listOf(first.await(), second.await()))
    }

    @Test fun revocationAtGateExitDropsClaimedValue() {
        val login = TangdaowanLogin()
        lateinit var authorization: TimetableAuthorization
        authorization = TimetableAuthorization { action ->
            action()
            authorization.revoke()
            true
        }
        login.bindAuthorization(authorization)
        val token = TangdaowanAppToken("fixture-token", login, authorization)
        assertEquals(null, token.takeIfCurrent())
        assertEquals(null, token.takeIfCurrent())
    }

    @Test fun gateRejectingAfterCallbackDoesNotReleaseToken() {
        val login = TangdaowanLogin()
        var reject = false
        val authorization = TimetableAuthorization { action -> action(); !reject }
        login.bindAuthorization(authorization)
        val token = TangdaowanAppToken("fixture-token", login, authorization)
        reject = true
        assertEquals(null, token.takeIfCurrent())
        assertEquals(null, token.takeIfCurrent())
    }

    @Test fun rejectedOrThrowingGateBurnsUnclaimedToken() {
        for (throws in listOf(false, true)) {
            val login = TangdaowanLogin()
            var valid = false
            val authorization = TimetableAuthorization { action ->
                if (throws && !valid) error("synthetic gate failure")
                if (valid) action()
                valid
            }
            login.bindAuthorization(authorization)
            val token = TangdaowanAppToken("fixture-token", login, authorization)
            assertEquals(null, token.takeIfCurrent())
            valid = true
            assertEquals(null, token.takeIfCurrent())
        }
    }

    @Test fun unknownBootstrapAndChallengeNeverSendPassword() = runTest {
        for (scenario in listOf("wrong-service", "other-host", "challenge", "wrong-form")) {
            var posts = 0
            var calls = 0
            val engine = MockEngine { req ->
                calls++
                if (req.method == HttpMethod.Post) posts++
                when (calls) {
                    1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, when (scenario) {
                        "wrong-service" -> CasService.GRADES.loginUrl
                        "other-host" -> "https://fixture.invalid/"
                        else -> CasService.TANGDAOWAN.loginUrl
                    }))
                    2 -> respond(if (scenario == "challenge") form + "<div>验证码</div>" else form.replace("<form method=\"post\"", "<form method=\"post\" action=\"${CasService.GRADES.loginUrl.replace("&", "&amp;")}\""))
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
                val result = repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate())
                assertEquals(if (scenario in listOf("challenge", "wrong-form")) PocketError.AUTH_REQUIRED else PocketError.PROTOCOL, result.error)
                assertEquals(0, posts)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun tokenFromOutsideOriginOrDuplicateIsNeverAccepted() = runTest {
        for (destination in listOf("https://fixture.invalid/libseat/#/login?token=bad", "/libseat/?token=one#/login?token=two", "/libseat/#/other?token=bad", "/other?token=bad")) {
            var calls = 0
            val engine = MockEngine { req ->
                calls++
                assertTrue(req.url.host in setOf("cas.upc.edu.cn", "libspace.upc.edu.cn"))
                when (calls) {
                    1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.TANGDAOWAN.loginUrl))
                    2 -> respond(form)
                    3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                    4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, destination))
                    else -> error("unapproved destination fetched")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
                assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate()).error)
                assertEquals(4, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun fixedQueryTokenAndBoundedMultiHop() = runTest {
        var calls = 0
        val engine = MockEngine { req ->
            calls++
            assertTrue(req.url.fragment.isEmpty())
            when (calls) {
                1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.TANGDAOWAN.loginUrl))
                2 -> respond(form)
                3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/libseat/"))
                5 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/libseat/?token=fixture-query"))
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
            val result = repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate())
            assertEquals("fixture-query", assertNotNull(result.value).takeIfCurrent())
            assertEquals(5, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun wrongTicketCallbackNeverFetched() = runTest {
        for (location in listOf(callback + "&ticket=ST-other", callback + "&redirect=https%3A%2F%2Ffixture.invalid", callback.replace("ST-fixture", "invalid"))) {
            var calls = 0
            val engine = MockEngine { req ->
                calls++
                when (calls) {
                    1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.TANGDAOWAN.loginUrl))
                    2 -> respond(form)
                    3 -> { assertEquals(HttpMethod.Post, req.method); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, location)) }
                    else -> error("invalid callback fetched")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
                assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "fixture-user", "fixture-password", gate()).error)
                assertEquals(3, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun cancelledAttemptDoesNotSendRequests() = runTest {
        var calls = 0
        val engine = MockEngine { calls++; error("cancelled request") }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            login.cancelRequests()
            assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture-user", "fixture-password", gate()).error)
            assertEquals(0, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun revokedBootstrapCannotStartCasOrSubmitPassword() = runTest {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val engine = MockEngine { calls++; entered.complete(Unit); release.await(); respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.TANGDAOWAN.loginUrl)) }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = TangdaowanLoginRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val authorization = gate()
            val pending = async { repo.completeSavedLogin(login, "fixture-user", "fixture-password", authorization) }
            entered.await(); authorization.revoke(); release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(1, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun fixedServiceAndTicketAreIsolated() {
        val service = CasService.TANGDAOWAN
        val url = assertNotNull(parseLoginUrl(service.loginUrl))
        assertTrue(service.isLogin(url))
        assertFalse(CasService.GRADES.isLogin(url))
        assertFalse(CasService.ESTATION_PERSONAL.isLogin(url))
        assertTrue(service.isCallback(assertNotNull(parseLoginUrl(callback))))
        assertFalse(service.isCallback(assertNotNull(parseLoginUrl(callback + "&ticket=ST-other"))))
        assertFalse(service.isCallback(assertNotNull(parseLoginUrl(callback + "&redirect=https%3A%2F%2Ffixture.invalid"))))
    }
}
