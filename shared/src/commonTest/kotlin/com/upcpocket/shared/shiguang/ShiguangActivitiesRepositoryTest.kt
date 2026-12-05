package com.upcpocket.shared.shiguang

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlin.test.*
import kotlin.time.Clock

class ShiguangActivitiesRepositoryTest {
    private val callback = "https://dekt.upc.edu.cn/caslogin.jsp?ticket=ST-fixture"
    private val list = """<div class="active_2_list"><div class="li"><a class="ellipsis" href="/actvMng/actvMngFront!jumpActvCampViewPageForWeb.action?actvModel.activityId=1">一</a></div><div class="li"><a class="ellipsis" href="/actvMng/actvMngFront!jumpSocialPracticeViewPageForWeb.action?actvModel.activityId=2">二</a></div></div>"""
    private fun gate() = TimetableAuthorization { it(); true }
    private fun repository(engine: MockEngine) = ShiguangActivitiesRepository(SchoolHttp(HttpClient(engine) { configureSchoolHttp() }), Clock.System)

    @Test fun webCallbackAndBothDetailsUseOnlyFixedReads() = runTest {
        val calls = mutableListOf<String>()
        val engine = MockEngine { req ->
            calls += "${req.method.value} ${req.url.host}${req.url.encodedPath}"
            when (calls.size) {
                1 -> respond("<html>captcha challenge</html>")
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location to listOf("/index.jsp"), HttpHeaders.SetCookie to listOf("SESSION=fixture; Path=/")))
                3 -> respond("<html>ready</html>")
                4 -> respond(list)
                5, 6 -> respond("<div class='activeD_l'><h1 class='t2'>详情</h1></div>")
                else -> error("unexpected request")
            }
        }
        val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
        assertTrue(login.canContinueOfficial())
        assertTrue(login.isWebCallback(callback)); assertFalse(login.isWebCallback("https://evil.example/caslogin.jsp?ticket=ST-fixture"))
        val first = assertNotNull(repo.completeWebCallback(login, callback, auth).value)
        assertFalse(login.canContinueOfficial())
        assertEquals(2, first.items.size)
        first.items.forEach { assertNotNull(repo.detail(login, it).value) }
        assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(login, callback, auth).error)
        assertEquals(6, calls.size)
        assertTrue(calls.drop(1).all { it.startsWith("GET dekt.upc.edu.cn/") })
        engine.close()
    }

    @Test fun savedPasswordIsSentOnceAndOldReferencesAreRejected() = runTest {
        val form = """<form method="post"><input name="username"><input type="password" name="password"><input name="type" value="username_password"><input name="execution" value="e1s1"><input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
        val calls = mutableListOf<String>()
        val engine = MockEngine { req ->
            calls += "${req.method.value} ${req.url.encodedPath}"
            when (calls.size) {
                1 -> respond(form)
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                3 -> respond("<html>ready</html>", headers = headersOf(HttpHeaders.SetCookie, "SESSION=fixture; Path=/"))
                4 -> respond(list)
                5 -> respond("<div class='active_2_list'></div>")
                else -> error("unexpected request")
            }
        }
        val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
        val first = assertNotNull(repo.completeSavedLogin(login, "fixture", "synthetic", auth).value)
        assertTrue(assertNotNull(repo.page(login, 2, "").value).items.isEmpty())
        assertEquals(PocketError.INVALID_INPUT, repo.detail(login, first.items.first()).error)
        assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
        assertEquals(1, calls.count { it.startsWith("POST ") })
        assertEquals(5, calls.size)
        engine.close()
    }

    @Test fun challengeFallsBackOnSameAttemptWithoutPasswordPost() = runTest {
        val calls = mutableListOf<String>()
        val engine = MockEngine { req ->
            calls += "${req.method.value} ${req.url.host}"
            when (calls.size) {
                1 -> respond("<html>captcha challenge</html>")
                2 -> respond("<html>ready</html>", headers = headersOf(HttpHeaders.SetCookie, "SESSION=fixture; Path=/"))
                3 -> respond(list)
                else -> error("unexpected request")
            }
        }
        val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
        assertNotNull(repo.completeWebCallback(login, callback, auth).value)
        assertTrue(calls.none { it.startsWith("POST") })
        assertEquals(3, calls.size)
        engine.close()
    }

    @Test fun callbackRequiresPendingChallengeAndMatchingGate() = runTest {
        var calls = 0
        val engine = MockEngine { calls++; respond(if (calls == 1) "challenge" else "", if (calls == 1) HttpStatusCode.OK else HttpStatusCode.InternalServerError) }
        val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
        assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(login, callback, auth).error)
        assertEquals(0, calls)
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
        assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(login, callback, gate()).error)
        assertEquals(1, calls)
        val replacement = repo.beginLogin()
        assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(login, callback, auth).error)
        assertEquals(PocketError.UPSTREAM, repo.completeSavedLogin(replacement, "fixture", "synthetic", auth).error)
        assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(replacement, callback, auth).error)
        assertEquals(2, calls)
        engine.close()
    }

    @Test fun rootSessionMustRemainStableAtProbePageAndDetail() = runTest {
        for (stage in listOf("probe", "page", "detail", "renew")) {
            var calls = 0
            val engine = MockEngine { req ->
                calls++
                when (calls) {
                    1 -> respond("challenge")
                    2 -> respond("<html>ready</html>", headers = headersOf(HttpHeaders.SetCookie, "SESSION=A; Path=/; HttpOnly"))
                    3 -> respond(list, headers = headersOf(HttpHeaders.SetCookie, "SESSION=${if (stage == "probe") "B" else "A"}; Path=/; HttpOnly; Max-Age=3600"))
                    4 -> respond(if (stage == "detail") "<div class='activeD_l'><h1 class='t2'>详情</h1></div>" else list, headers = headersOf(HttpHeaders.SetCookie, "SESSION=${if (stage == "renew") "A" else "B"}; Path=/; HttpOnly; Max-Age=3600"))
                    else -> error("unexpected request ${req.url.encodedPath}")
                }
            }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            val first = repo.completeWebCallback(login, callback, auth)
            if (stage == "probe") assertEquals(PocketError.AUTH_REQUIRED, first.error) else {
                val item = assertNotNull(first.value).items.first()
                val result = if (stage == "detail") repo.detail(login, item) else repo.page(login, 2, "")
                assertEquals(if (stage == "renew") null else PocketError.AUTH_REQUIRED, result.error)
                if (stage != "renew") assertEquals(PocketError.AUTH_REQUIRED, repo.page(login, 3, "").error)
            }
            assertEquals(if (stage == "probe") 3 else 4, calls)
            engine.close()
        }
    }

    @Test fun literalRedirectUsesApprovedSecondStage() = runTest {
        val calls = mutableListOf<String>()
        val engine = MockEngine { req ->
            calls += req.url.encodedPath
            when (calls.size) {
                1 -> respond("challenge")
                2 -> respond("<script>var pcRedirectUrl='/sysmng/login!loginByUserNoForCas.action?userName=fixture';</script>")
                3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location to listOf("/web/index.html"), HttpHeaders.SetCookie to listOf("SESSION=A; Path=/")))
                4 -> respond("<html>ready</html>")
                5 -> respond(list)
                else -> error("unexpected request")
            }
        }
        val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
        assertNotNull(repo.completeWebCallback(login, callback, auth).value)
        assertEquals("/sysmng/login!loginByUserNoForCas.action", calls[2])
        assertEquals("/web/index.html", calls[3])
        assertEquals(5, calls.size)
        engine.close()
    }

    @Test fun inertRedirectDoesNotStartSecondStage() = runTest {
        for (body in listOf("<!-- var pcRedirectUrl='/sysmng/login!loginByUserNoForCas.action?userName=fixture'; -->", "<script>var text=\"pcRedirectUrl='/sysmng/login!loginByUserNoForCas.action?userName=fixture'\";</script>")) {
            var calls = 0
            val engine = MockEngine {
                calls++
                when (calls) {
                    1 -> respond("challenge")
                    2 -> respond(body, headers = headersOf(HttpHeaders.SetCookie, "SESSION=A; Path=/"))
                    else -> error("unexpected continuation")
                }
            }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            assertEquals(PocketError.PROTOCOL, repo.completeWebCallback(login, callback, auth).error)
            assertEquals(2, calls)
            engine.close()
        }
    }

    @Test fun savedSuccessThenBusinessFailureDoesNotOfferCallback() = runTest {
        val form = """<form method="post"><input name="username"><input type="password" name="password"><input name="type" value="username_password"><input name="execution" value="e1s1"><input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
        for (scenario in listOf("401", "missing", "challenge", "unknown")) {
            var calls = 0
            val engine = MockEngine {
                calls++
                when (calls) {
                    1 -> respond(form)
                    2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, callback))
                    3 -> when (scenario) {
                        "401" -> respond("", HttpStatusCode.Unauthorized)
                        "missing" -> respond("<html>ready</html>")
                        "challenge" -> respond("<html>请输入验证码</html>", headers = headersOf(HttpHeaders.SetCookie, "SESSION=A; Path=/"))
                        else -> respond("<html><iframe src='/unknown'></iframe></html>", headers = headersOf(HttpHeaders.SetCookie, "SESSION=A; Path=/"))
                    }
                    else -> error("unexpected list probe or callback")
                }
            }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertFalse(login.canContinueOfficial())
            assertEquals(if (scenario == "unknown") PocketError.PROTOCOL else PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            assertFalse(login.canContinueOfficial())
            assertEquals(PocketError.SUPERSEDED, repo.completeWebCallback(login, callback, auth).error)
            assertEquals(3, calls)
            engine.close()
        }
    }

    @Test fun officialContinuationEndsOnCancelRevokeAndReplacement() = runTest {
        for (case in listOf("cancel", "revoke", "end", "replace")) {
            val engine = MockEngine { respond("captcha") }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            assertTrue(login.canContinueOfficial())
            when (case) { "cancel" -> login.cancelRequests(); "revoke" -> auth.revoke(); "end" -> repo.end(login); else -> repo.beginLogin() }
            assertFalse(login.canContinueOfficial())
            engine.close()
        }
    }

    @Test fun passiveAndroidLandingAndActiveMarkupAreDistinguished() = runTest {
        val cases = listOf(
            "<html>ready</html>" to null,
            "<html><body><p>可用</p></body></html>" to null,
            "<html><form></form></html>" to PocketError.PROTOCOL,
            "<html><script>go()</script></html>" to PocketError.PROTOCOL,
            "<html><meta http-equiv='refresh' content='0;url=/other'></html>" to PocketError.PROTOCOL,
            "<html><a href='/other'>继续</a></html>" to PocketError.PROTOCOL,
            "<html>验证码</html>" to PocketError.AUTH_REQUIRED,
            "<html>Please verify your identity</html>" to PocketError.AUTH_REQUIRED,
            "<html>Two-step authentication required</html>" to PocketError.AUTH_REQUIRED,
            "<html>&#39564;&#35777;&#30721;</html>" to PocketError.PROTOCOL,
            "<html><div>unterminated</html>" to PocketError.PROTOCOL,
        )
        for ((body, expected) in cases) {
            var calls = 0
            val engine = MockEngine {
                calls++
                when (calls) {
                    1 -> respond("captcha")
                    2 -> respond(body, headers = headersOf(HttpHeaders.SetCookie, "SESSION=A; Path=/"))
                    3 -> respond(list)
                    else -> error("unexpected request")
                }
            }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            assertEquals(expected, repo.completeWebCallback(login, callback, auth).error, body)
            assertEquals(if (expected == null) 3 else 2, calls, body)
            engine.close()
        }
    }

    @Test fun missingSessionOrContainerAndRevocationFailClosed() = runTest {
        for (scenario in listOf("session", "container", "revoke")) {
            var calls = 0
            val engine = MockEngine {
                calls++
                when (calls) {
                    1 -> respond("<html>captcha challenge</html>")
                    2 -> respond("<html>ready</html>", headers = if (scenario == "session") headersOf() else headersOf(HttpHeaders.SetCookie, "SESSION=fixture; Path=/"))
                    3 -> respond(if (scenario == "container") "unexpected" else list)
                    else -> error("unexpected request")
                }
            }
            val repo = repository(engine); val login = repo.beginLogin(); val auth = gate()
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "fixture", "synthetic", auth).error)
            if (scenario == "revoke") auth.revoke()
            val result = repo.completeWebCallback(login, callback, auth)
            assertEquals(when (scenario) { "session" -> PocketError.AUTH_REQUIRED; "container" -> PocketError.PROTOCOL; else -> PocketError.SUPERSEDED }, result.error)
            assertEquals(if (scenario == "revoke") 1 else if (scenario == "session") 2 else 3, calls)
            engine.close()
        }
    }
}
