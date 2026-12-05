package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.http.HttpMethod
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlin.time.Clock

class EStationPersonalTest {
    private val landing = "https://service.upc.edu.cn/v2/site/index"
    private val cookie = listOf(EStationWebCookie("session", "synthetic", "service.upc.edu.cn", "/", Long.MAX_VALUE))
    @Test fun savedLoginChecksBusinessProbeAndLoadsOnlyReadPaths() = runTest {
        val seen = mutableListOf<String>()
        val repo = EStationPersonalRepository(HttpClient(MockEngine { req ->
            seen += "${req.method.value} ${req.url.encodedPath}"
            when (seen.size) {
                1 -> respond("""<form method="post"><input name="username" type="text"><input name="password" type="password"><input name="type" type="hidden" value="username_password"><input name="_eventId" type="hidden" value="submit"><input name="execution" type="hidden" value="synthetic"></form>""")
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://service.upc.edu.cn/site/login/cas-login?ticket=ST-synthetic&redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fv2%2Fsite%2Findex"))
                3 -> respond("", headers = headersOf(HttpHeaders.SetCookie, "session=synthetic; Path=/"))
                4 -> { assertEquals("session=synthetic", req.headers[HttpHeaders.Cookie]); respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json")) }
                5 -> respond("""{"e":0,"d":{"total":0,"list":[]}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
                else -> error("unexpected request")
            }
        }) { followRedirects = false }, Clock.System)
        val login = repo.beginLogin(); val gate = TimetableAuthorization { action -> action(); true }
        assertNotNull(repo.completeSavedLogin(login, "synthetic", "synthetic", gate).value)
        assertEquals(0, assertNotNull(repo.loadPage(login, EStationPersonalSection.PENDING, 1).value).total)
        assertEquals(listOf("GET /cas/login", "POST /cas/login", "GET /site/login/cas-login", "GET /site/message/count", "GET /site/my-task/todo"), seen)
    }

    @Test fun challengeKeepsSameAuthorizedWebAttemptAndNeverPosts() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { req ->
            calls++
            assertEquals(HttpMethod.Get, req.method)
            if (calls == 1) respond("<p>验证码</p>") else respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }) { followRedirects = false }, Clock.System)
        val login = repo.beginLogin(); val gate = TimetableAuthorization { action -> action(); true }
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(login, "synthetic", "synthetic", gate).error)
        assertNotNull(repo.completeAuthorizedLogin(login, landing, cookie, gate).value)
        assertEquals(2, calls)
    }

    @Test fun savedLoginRejectsWrongBusinessRedirect() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            when (++calls) {
                1 -> respond("""<form method="post"><input name="username" type="text"><input name="password" type="password"><input name="type" type="hidden" value="username_password"><input name="_eventId" type="hidden" value="submit"><input name="execution" type="hidden" value="synthetic"></form>""")
                2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://service.upc.edu.cn/site/login/cas-login?ticket=ST-synthetic&redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fwrong"))
                else -> error("unexpected request")
            }
        }) { followRedirects = false }, Clock.System)
        assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "synthetic", "synthetic", TimetableAuthorization { action -> action(); true }).error)
        assertEquals(2, calls)
    }

    @Test fun cancelledLoginRejectsLaterRequests() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { calls++; respond("{}") }), Clock.System)
        val login = repo.beginLogin(); login.cancelRequests()
        assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(login, "synthetic", "synthetic", TimetableAuthorization { action -> action(); true }).error)
        assertEquals(0, calls)
    }

    @Test fun revokedAccountGateAndOtherBusinessCookiesNeverAuthorize() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { calls++; respond("{}") }) { followRedirects = false }, Clock.System)
        val gate = TimetableAuthorization { action -> action(); true }
        gate.revoke()
        val first = repo.beginLogin()
        assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(first, "synthetic", "synthetic", gate).error)
        assertEquals(0, calls)
        val second = repo.beginLogin()
        val foreign = listOf(EStationWebCookie("session", "synthetic", "app.upc.edu.cn", "/", Long.MAX_VALUE))
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeAuthorizedLogin(second, landing, foreign, TimetableAuthorization { action -> action(); true }).error)
        assertEquals(0, calls)
    }

    @Test fun revokedAtCommitNeverReturnsProbeOrPage() = runTest {
        for (cancelAttempt in listOf(false, true)) {
            var allowed = true
            var calls = 0
            val repo = EStationPersonalRepository(HttpClient(MockEngine {
                calls++
                val body = if (calls == 1) """{"e":0,"d":{}}""" else """{"e":0,"d":{"total":0,"list":[]}}"""
                respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            }) { followRedirects = false }, Clock.System)
            val gate = TimetableAuthorization { action -> if (allowed) action(); allowed }
            val login = repo.beginLogin()
            repo.beforeCommit = { if (cancelAttempt) login.cancelRequests() else allowed = false }
            assertEquals(PocketError.SUPERSEDED, repo.completeAuthorizedLogin(login, landing, cookie, gate).error)
            assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
            assertEquals(1, calls)
        }
        for (cancelAttempt in listOf(false, true)) {
            var allowed = true
            var calls = 0
            val repo = EStationPersonalRepository(HttpClient(MockEngine {
                calls++
                val body = if (calls == 1) """{"e":0,"d":{}}""" else """{"e":0,"d":{"total":0,"list":[]}}"""
                respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            }) { followRedirects = false }, Clock.System)
            val gate = TimetableAuthorization { action -> if (allowed) action(); allowed }
            val login = repo.beginLogin()
            assertNotNull(repo.completeAuthorizedLogin(login, landing, cookie, gate).value)
            repo.beforeCommit = { if (cancelAttempt) login.cancelRequests() else allowed = false }
            assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
            assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
            assertEquals(2, calls)
        }
    }

    @Test fun nativeProbeRetainsCookieSecurityAttributes() = runTest {
        val renewals = listOf(
            "session=synthetic; Path=/; Secure; HttpOnly; Max-Age=3600" to true,
            "session=synthetic; Path=/; HttpOnly" to false,
            "session=synthetic; Path=/; Secure" to false,
            "session=synthetic; Path=/; Secure; HttpOnly; Domain=service.upc.edu.cn" to false,
        )
        for ((renewal, accepted) in renewals) {
            var calls = 0
            val repo = EStationPersonalRepository(HttpClient(MockEngine { request ->
                when (++calls) {
                    1 -> respond("""<form method="post"><input name="username" type="text"><input name="password" type="password"><input name="type" type="hidden" value="username_password"><input name="_eventId" type="hidden" value="submit"><input name="execution" type="hidden" value="synthetic"></form>""")
                    2 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://service.upc.edu.cn/site/login/cas-login?ticket=ST-synthetic&redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fv2%2Fsite%2Findex"))
                    3 -> respond("", headers = headersOf(HttpHeaders.SetCookie, "session=synthetic; Path=/; Secure; HttpOnly"))
                    4 -> {
                        assertEquals("session=synthetic", request.headers[HttpHeaders.Cookie])
                        respond("""{"e":0,"d":{}}""", headers = io.ktor.http.Headers.build {
                            append(HttpHeaders.ContentType, "application/json"); append(HttpHeaders.SetCookie, renewal)
                        })
                    }
                    else -> error("unexpected request")
                }
            }) { followRedirects = false }, Clock.System)
            val result = repo.completeSavedLogin(repo.beginLogin(), "synthetic", "synthetic", TimetableAuthorization { action -> action(); true })
            if (accepted) assertNotNull(result.value) else assertEquals(PocketError.AUTH_REQUIRED, result.error)
            assertEquals(4, calls)
        }
    }

    @Test fun scopedProbeAndPages() = runTest {
        val paths = mutableListOf<String>()
        val repo = EStationPersonalRepository(HttpClient(MockEngine { req ->
            paths.add(req.url.encodedPath + "?" + req.url.encodedQuery)
            assertEquals("session=synthetic", req.headers[HttpHeaders.Cookie])
            val body = when (req.url.encodedPath) {
                "/site/message/count" -> """{"e":0,"d":{"num":[]}}"""
                "/site/my-task/todo" -> """{"e":0,"d":{"total":1,"list":[{"app_name":"合成事项 A","status":1,"node_name":"合成节点","thirdparty_id":1}]}}"""
                else -> """{"e":0,"d":{"total":2,"list":[{"thirdparty_name":"合成在办 A","nodes":[{}],"percent":0},{"app_name":"合成在办 B","nodes":[],"percent":60}]}}"""
            }
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }) { followRedirects = false }, Clock.System)
        val login = repo.beginLogin()
        assertTrue(login.allowsNavigation(login.loginUrl))
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        val pending = assertNotNull(repo.loadPage(login, EStationPersonalSection.PENDING, 1).value)
        assertEquals("合成事项 A", pending.items.single().title)
        assertTrue(pending.items.single().thirdParty)
        val apps = assertNotNull(repo.loadPage(login, EStationPersonalSection.APPLICATIONS, 1).value)
        assertEquals(0, apps.items.first().progressPercent)
        assertEquals(1, apps.items.first().nodeCount)
        assertEquals(null, apps.items.last().progressPercent)
        assertEquals("/site/my-task/todo?p=1&page_size=20&status=1", paths[1])
        repo.end(login)
        assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
    }
    @Test fun emptyCookiesAndBadLandingNeverSend() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { calls++; respond("{}") }), Clock.System)
        val a = repo.beginLogin()
        assertEquals(PocketError.INVALID_INPUT, repo.completeLogin(a, "https://evil.invalid/", cookie).error)
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(a, landing, listOf(EStationWebCookie("s", "v", "evil.invalid", "/", Long.MAX_VALUE))).error)
        assertEquals(0, calls)
    }
    @Test fun lateProbeIsSupersededAndOldEndCannotClearNew() = runTest {
        val started = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            calls++
            if (calls == 1) { started.complete(Unit); release.await() }
            respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }), Clock.System)
        val a = repo.beginLogin(); val old = async { repo.completeLogin(a, landing, cookie) }
        started.await(); val b = repo.beginLogin(); repo.end(a); release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED, old.await().error)
        assertNotNull(repo.completeLogin(b, landing, cookie).value)
    }
    @Test fun authorizationLossClearsSession() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            calls++
            if (calls == 1) respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
            else respond("", HttpStatusCode.Unauthorized)
        }), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        assertEquals(PocketError.AUTH_REQUIRED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
        assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
        assertEquals(2, calls)
    }
    @Test fun cookieRotationAndLatePageAreScoped() = runTest {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { req ->
            calls++
            when (calls) {
                1 -> respond("""{"e":0,"d":{}}""", headers = io.ktor.http.Headers.build {
                    append(HttpHeaders.ContentType, "application/json")
                    append(HttpHeaders.SetCookie, "session=rotated; Path=/; Secure")
                })
                2 -> {
                    assertEquals("session=rotated; anchor=fixture", req.headers[HttpHeaders.Cookie])
                    started.complete(Unit); release.await()
                    respond("""{"e":0,"d":{"total":0,"list":[]}}""", headers = io.ktor.http.Headers.build {
                        append(HttpHeaders.ContentType, "application/json")
                        append(HttpHeaders.SetCookie, "session=stale; Path=/")
                    })
                }
                else -> respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
            }
        }), Clock.System)
        val a = repo.beginLogin()
        assertNotNull(repo.completeLogin(a, landing, cookie + EStationWebCookie("anchor", "fixture", "service.upc.edu.cn", "/", Long.MAX_VALUE)).value)
        val pending = async { repo.loadPage(a, EStationPersonalSection.PENDING, 1) }
        started.await()
        val b = repo.beginLogin()
        release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED, pending.await().error)
        assertNotNull(repo.completeLogin(b, landing, cookie).value)
    }
    @Test fun probeOnlyCookieCannotConfirmAuthorization() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { req ->
            calls++
            assertEquals("probe=fixture", req.headers[HttpHeaders.Cookie])
            respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }) { followRedirects = false }, Clock.System)
        val login = repo.beginLogin()
        val probeOnly = listOf(EStationWebCookie("probe", "fixture", "service.upc.edu.cn", "/site/message", Long.MAX_VALUE))
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(login, landing, probeOnly).error)
        assertEquals(1, calls)
    }

    @Test fun strictProbeAndPageValidation() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            calls++
            val body = if (calls == 1) """{"e":"0","d":{}}""" else """{"e":0,"d":{}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }), Clock.System)
        val a = repo.beginLogin()
        assertEquals(PocketError.PROTOCOL, repo.completeLogin(a, landing, cookie).error)
        val b = repo.beginLogin()
        assertNotNull(repo.completeLogin(b, landing, cookie).value)
        assertEquals(PocketError.INVALID_INPUT, repo.loadPage(b, EStationPersonalSection.PENDING, 51).error)
        assertEquals(2, calls)
    }

    @Test fun navigationRequiresExactServiceAndCallback() = runTest {
        val repo = EStationPersonalRepository(HttpClient(MockEngine { error("unexpected network") }), Clock.System)
        val login = repo.beginLogin()
        assertTrue(login.allowsNavigation(login.loginUrl))
        assertTrue(login.loginUrl.contains("from=wap&noAutoRedirect=1"))
        val service = "https%3A%2F%2Fservice.upc.edu.cn%2Fsite%2Flogin%2Fcas-login%3Fredirect_url%3Dhttps%253A%252F%252Fservice.upc.edu.cn%252Fv2%252Fsite%252Findex"
        assertTrue(login.allowsNavigation("https://cas.upc.edu.cn/cas/login?service=$service"))
        assertEquals(false, login.allowsNavigation("https://cas.upc.edu.cn/cas/login?service=$service&service=$service"))
        assertEquals(false, login.allowsNavigation("https://cas.upc.edu.cn/cas/login?service=https%3A%2F%2Fevil.invalid"))
        val callback = "https://service.upc.edu.cn/site/login/cas-login?ticket=fixture&redirect_url=https%3A%2F%2Fservice.upc.edu.cn%2Fv2%2Fsite%2Findex"
        assertTrue(login.allowsNavigation(callback))
        assertEquals(false, login.allowsNavigation("$callback&ticket=duplicate"))
        assertEquals(false, login.allowsNavigation("https://service.upc.edu.cn/site/login/cas-login?ticket=fixture&redirect_url=https%3A%2F%2Fevil.invalid"))
    }
    @Test fun probeRejectsJsonSubtypeOtherThanApplicationJson() = runTest {
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            respond("""{"e":0,"d":{}}""", headers = headersOf(HttpHeaders.ContentType, "application/x-json"))
        }), Clock.System)
        val login = repo.beginLogin()
        assertEquals(PocketError.PROTOCOL, repo.completeLogin(login, landing, cookie).error)
    }

    @Test fun progressRejectsInvalidPercent() = runTest {
        for (percent in listOf("-1", "101", "\"50\"", "1.5")) {
            var calls = 0
            val repo = EStationPersonalRepository(HttpClient(MockEngine {
                calls++
                val body = if (calls == 1) """{"e":0,"d":{}}"""
                else """{"e":0,"d":{"total":1,"list":[{"app_name":"fixture","nodes":[{}],"percent":$percent}]}}"""
                respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            }), Clock.System)
            val login = repo.beginLogin()
            assertNotNull(repo.completeLogin(login, landing, cookie).value)
            assertEquals(PocketError.PROTOCOL, repo.loadPage(login, EStationPersonalSection.APPLICATIONS, 1).error)
        }
    }

    @Test fun malformedSetCookieDoesNotDiscardSessionOrResponse() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine { request ->
            calls++
            if (calls > 1) assertEquals("session=rotated; anchor=fixture", request.headers[HttpHeaders.Cookie])
            val body = if (calls == 1) """{"e":0,"d":{}}"""
            else """{"e":0,"d":{"total":1,"list":[{"task_name":"合成事项"}]}}"""
            respond(body, headers = io.ktor.http.Headers.build {
                append(HttpHeaders.ContentType, "application/json")
                append(HttpHeaders.SetCookie, ";")
                append(HttpHeaders.SetCookie, "")
                append(HttpHeaders.SetCookie, "session=incomplete%0; \$x-enc=URI_ENCODING; Path=/")
                if (calls == 1) append(HttpHeaders.SetCookie, "session=rotated; Path=/; Secure")
            })
        }), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie + EStationWebCookie("anchor", "fixture", "service.upc.edu.cn", "/", Long.MAX_VALUE)).value)
        val first = assertNotNull(repo.loadPage(login, EStationPersonalSection.PENDING, 1).value)
        assertEquals("合成事项", first.items.single().title)
        assertNotNull(repo.loadPage(login, EStationPersonalSection.PENDING, 1).value)
        assertEquals(3, calls)
    }
    @Test fun pendingStatusUsesTextOrNumericStatus() = runTest {
        val repo = EStationPersonalRepository(HttpClient(MockEngine { request ->
            val body = if (request.url.encodedPath == "/site/message/count") {
                """{"e":0,"d":{}}"""
            } else {
                """
                {"e":0,"d":{"total":5,"list":[
                    {"task_status":"办理中"},
                    {"task_status":2},
                    {"status":1},
                    {"status":"1"},
                    {"status":2147483648}
                ]}}
                """.trimIndent()
            }
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        val page = assertNotNull(repo.loadPage(login, EStationPersonalSection.PENDING, 1).value)
        assertEquals(listOf("办理中", "2", "1", null, null), page.items.map { it.status })
    }

    @Test fun cookieDeletionStillEndsSession() = runTest {
        var calls = 0
        val repo = EStationPersonalRepository(HttpClient(MockEngine {
            calls++
            val body = if (calls == 1) """{"e":0,"d":{}}"""
            else """{"e":0,"d":{"total":0,"list":[]}}"""
            respond(body, headers = io.ktor.http.Headers.build {
                append(HttpHeaders.ContentType, "application/json")
                if (calls == 2) {
                    append(HttpHeaders.SetCookie, ";")
                    append(HttpHeaders.SetCookie, "session=; Path=/; Max-Age=0")
                }
            })
        }), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        assertEquals(PocketError.AUTH_REQUIRED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
        assertEquals(PocketError.SUPERSEDED, repo.loadPage(login, EStationPersonalSection.PENDING, 1).error)
        assertEquals(2, calls)
    }

}
