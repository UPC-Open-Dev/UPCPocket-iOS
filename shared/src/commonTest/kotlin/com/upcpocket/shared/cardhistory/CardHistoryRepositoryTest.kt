package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.*
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.*
import kotlinx.coroutines.test.runTest
import kotlin.test.*
import kotlin.time.Clock

class CardHistoryRepositoryTest {
    private val form = """<form method="post"><input name="username"><input type="password" name="password">
        <input name="type" value="username_password"><input name="execution" value="e1s1">
        <input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
    private val empty = """{"code":200,"data":{"total":0,"pages":0,"records":[]}}"""
    private fun gate() = TimetableAuthorization { action -> action(); true }

    @Test fun directAndTicketAreDistinctAndIdentityPrecedesPage() = runTest {
        for (scenario in listOf("direct", "ticket", "mismatch")) {
            val calls = mutableListOf<String>()
            val engine = MockEngine { req ->
                assertEquals("https", req.url.protocol.name)
                calls += "${req.method.value} ${req.url.encodedPath}"
                when (req.url.encodedPath) {
                    "/berserker-auth/cas/redirect/wislearn" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.CARD.loginUrl))
                    "/cas/login" -> if (req.method == HttpMethod.Get) respond(form) else {
                        assertTrue(req.headers[HttpHeaders.Cookie].orEmpty().contains("service=http://mb-xyk.upc.edu.cn/"))
                        val result = if (scenario == "ticket") "ticket=fixture-ticket" else "synjones-auth=fixture-token"
                        respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "$CARD_ORIGIN/plat/?$result"))
                    }
                    "/berserker-auth/oauth/token" -> respond("""{"access_token":"fixture-token"}""")
                    "/berserker-base/user" -> {
                        assertEquals("bearer fixture-token", req.headers["synjones-auth"])
                        respond(if (scenario == "mismatch") """{"code":200,"data":{"sno":"S99999998"}}""" else """{"code":200,"data":{"sno":"S99999999"}}""")
                    }
                    "/berserker-search/search/personal/turnover" -> respond(empty)
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = CardHistoryRepository(SchoolHttp(client), Clock.System)
                val result = repo.loadFirstPage(repo.beginLogin(), "S99999999", "fixture-password", gate())
                if (scenario == "mismatch") assertEquals(PocketError.AUTH_REQUIRED, result.error) else assertNotNull(result.value)
                assertEquals(if (scenario == "ticket") 1 else 0, calls.count { it.endsWith("/berserker-auth/oauth/token") })
                assertEquals(if (scenario == "mismatch") 0 else 1, calls.count { it.endsWith("/berserker-search/search/personal/turnover") })
                assertEquals(1, calls.count { it == "POST /cas/login" })
            } finally { client.close(); engine.close() }
        }
    }
    @Test fun callbackPolicyAndOfficialResultAreBound() = runTest {
        val callback = "http://$CARD_HOST$CARD_CALLBACK?ticket=ST-fixture"
        val base = cardUrl("$CARD_ORIGIN/")!!
        assertEquals("https", cardHop(base, callback)?.protocol?.name)
        assertNull(cardHop(base, "$callback&ticket=ST-other"))
        assertNull(cardHop(base, "http://$CARD_HOST/plat/?ticket=fixture"))
        assertNull(cardHop(base, "https://evil.example/plat/?ticket=fixture"))
        assertNull(cardResult(cardUrl("$CARD_ORIGIN/plat/?ticket=a&synjones-auth=b")!!))
        val login = CardHistoryLogin()
        assertFalse(login.isOfficialResult("$CARD_ORIGIN/plat/?ticket=a", "GET", false))
        assertTrue(login.isOfficialResult("$CARD_ORIGIN/plat/?ticket=a", "GET", true))
        assertNull(login.upgradeWebNavigation(callback, "POST", true))
        assertNotNull(login.upgradeWebNavigation(callback, "GET", true))
        login.cancelRequests()
        assertFalse(login.isOfficialResult("$CARD_ORIGIN/plat/?ticket=a", "GET", true))
    }
    @Test fun challengeAllowsOneOfficialResultWithoutRepeatingPassword() = runTest {
        var posts = 0
        var reads = 0
        val engine = MockEngine { req ->
            when (req.url.encodedPath) {
                "/berserker-auth/cas/redirect/wislearn" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.CARD.loginUrl))
                "/cas/login" -> { if (req.method == HttpMethod.Post) posts++; respond("<html>captcha</html>") }
                "/berserker-base/user" -> respond("""{"code":200,"data":{"sno":"S99999999"}}""")
                "/berserker-search/search/personal/turnover" -> { reads++; respond(empty) }
                else -> error("unexpected request")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = CardHistoryRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val authorization = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.loadFirstPage(login, "S99999999", "fixture-password", authorization).error)
            assertEquals(0, posts)
            assertTrue(login.canContinueOfficial())
            val result = "$CARD_ORIGIN/plat/?synjones-auth=fixture-token"
            assertNotNull(repo.completeOfficialResult(login, result, authorization).value)
            assertFalse(login.canContinueOfficial())
            assertEquals(PocketError.SUPERSEDED, repo.completeOfficialResult(login, result, authorization).error)
            assertEquals(1, reads)
            assertEquals(0, posts)
        } finally { client.close(); engine.close() }
    }

    @Test fun rawQueriesAndInactiveScriptsFailClosed() {
        val base = cardUrl("$CARD_ORIGIN/")!!
        assertNull(cardUrl("$CARD_ORIGIN/plat/?synjones-auth=fixture" + "&".repeat(1001) + "ticket=other"))
        assertNull(cardUrl("$CARD_ORIGIN/plat/?synjones-auth=fixture&&ticket=other"))
        assertNull(cardHop(base, "http://$CARD_HOST$CARD_CALLBACK?ticket=ST-fixture&&"))
        assertNull(cardCasEntry(CasService.CARD.loginUrl + "&&service=other"))
        val raw = "http://$CARD_HOST$CARD_CALLBACK?ticket=ST-fixture%3A80"
        val target = assertNotNull(cardHop(base, raw))
        assertEquals("ticket=ST-fixture%3A80", target.toString().substringAfter('?'))
        assertEquals("ST-fixture:80", target.parameters["ticket"])
        val result = "$CARD_ORIGIN/plat/?ticket=fixture"
        assertEquals(result, cardPageRedirect("<script>window.location.href='$result';</script>"))
        assertEquals(result, cardPageRedirect("<script>location.replace('$result');</script>"))
        for (body in listOf(
            "<!-- <script>location.href='$result'</script> -->",
            "<script>if (false) { location.href='$result' }</script>",
            "<script>// location.href='$result'</script>",
            "<script>var a=\"location.href='$result'\"</script>",
            "<script>location.href='$result'</script><script>other()</script>",
            "<script>location.href='$result'</script><p>验证码</p>"
        )) assertNull(cardPageRedirect(body), body)
    }

    @Test fun ambiguousIdentityAndBusinessFailuresNeverEnableOfficialHandoff() = runTest {
        val identityBodies = listOf(
            """{"code":200,"data":{"sno":"S00000001","sno":"S99999999"}}""",
            """{"code":200,"data":{"sno":"S00000001","s\u006eo":"S99999999"}}""",
            """{"code":200,"data":{"sno":"S99999999"},"data":{"sno":"S99999999"}}""",
            """{"code":200,"data":{"nested":{"sno":"S00000001","sno":"S99999999"}}}""",
            """{"code":401,"data":{}}""",
            """{"code":403,"data":{}}""",
            """{"code":200,"data":{"sno":"S00000001"}}"""
        )
        for (scenario in identityBodies + listOf("http401", "http403")) {
            var calls = 0; var reads = 0
            val engine = MockEngine { req ->
                calls++
                when (req.url.encodedPath) {
                    "/berserker-auth/cas/redirect/wislearn" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.CARD.loginUrl))
                    "/cas/login" -> if (req.method == HttpMethod.Get) respond(form) else respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "$CARD_ORIGIN/plat/?synjones-auth=fixture-token"))
                    "/berserker-base/user" -> when (scenario) {
                        "http401" -> respond("", HttpStatusCode.Unauthorized)
                        "http403" -> respond("", HttpStatusCode.Forbidden)
                        else -> respond(scenario)
                    }
                    "/berserker-search/search/personal/turnover" -> { reads++; respond(empty) }
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = CardHistoryRepository(SchoolHttp(client), Clock.System)
                val login = repo.beginLogin(); val authorization = gate()
                assertFalse(login.canContinueOfficial())
                assertNotNull(repo.loadFirstPage(login, "S99999999", "fixture", authorization).error)
                assertEquals(0, reads)
                assertFalse(login.canContinueOfficial())
                val before = calls
                assertEquals(PocketError.SUPERSEDED, repo.completeOfficialResult(login, "$CARD_ORIGIN/plat/?ticket=fixture", authorization).error)
                assertEquals(before, calls)
                repo.end(login)
                assertFalse(login.canContinueOfficial())
            } finally { client.close(); engine.close() }
        }
    }
    @Test fun inertCallbackNeverExchangesTicket() = runTest {
        val result = "$CARD_ORIGIN/plat/?ticket=fixture"
        for (body in listOf(
            "<!-- <script>location.href='$result'</script> -->", "<script>if(false){location.href='$result'}</script>",
            "<script>LOCATION.HREF='$result';</script>", "<script>WINDOW.location.href='$result';</script>",
            "<script>location.HREF='$result';</script>", "<script>location.REPLACE('$result');</script>",
            "<script>location.Assign('$result');</script>"
        )) {
            var exchanges = 0
            var businessReads = 0
            val engine = MockEngine { req ->
                when (req.url.encodedPath) {
                    "/berserker-auth/cas/redirect/wislearn" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.CARD.loginUrl))
                    "/cas/login" -> if (req.method == HttpMethod.Get) respond(form) else respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://$CARD_HOST$CARD_CALLBACK?ticket=ST-fixture"))
                    CARD_CALLBACK -> respond(body)
                    "/berserker-auth/oauth/token" -> { exchanges++; respond("{}") }
                    "/berserker-base/user", "/berserker-search/search/personal/turnover" -> { businessReads++; respond("{}") }
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = CardHistoryRepository(SchoolHttp(client), Clock.System)
                val login = repo.beginLogin()
                assertEquals(PocketError.AUTH_REQUIRED, repo.loadFirstPage(login, "S99999999", "fixture", gate()).error)
                assertTrue(login.canContinueOfficial())
                assertEquals(0, exchanges)
                assertEquals(0, businessReads)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun turnoverUnauthorizedDoesNotOfferOfficialContinuation() = runTest {
        for (businessBody in listOf("http401", "http403", """{"code":401,"data":{}}""", """{"code":403,"data":{}}""")) {
            var calls = 0
            val engine = MockEngine { req ->
                calls++
                when (req.url.encodedPath) {
                    "/berserker-auth/cas/redirect/wislearn" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, CasService.CARD.loginUrl))
                    "/cas/login" -> if (req.method == HttpMethod.Get) respond(form) else respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "$CARD_ORIGIN/plat/?synjones-auth=fixture"))
                    "/berserker-base/user" -> respond("""{"code":200,"data":{"sno":"S99999999"}}""")
                    "/berserker-search/search/personal/turnover" -> when (businessBody) {
                        "http401" -> respond("", HttpStatusCode.Unauthorized)
                        "http403" -> respond("", HttpStatusCode.Forbidden)
                        else -> respond(businessBody)
                    }
                    else -> error("unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = CardHistoryRepository(SchoolHttp(client), Clock.System)
                val login = repo.beginLogin(); val gate = gate()
                assertEquals(PocketError.AUTH_REQUIRED, repo.loadFirstPage(login, "S99999999", "fixture", gate).error)
                assertFalse(login.canContinueOfficial())
                val before = calls
                assertEquals(PocketError.SUPERSEDED, repo.completeOfficialResult(login, "$CARD_ORIGIN/plat/?ticket=fixture", gate).error)
                assertEquals(before, calls)
            } finally { client.close(); engine.close() }
        }
    }

}
