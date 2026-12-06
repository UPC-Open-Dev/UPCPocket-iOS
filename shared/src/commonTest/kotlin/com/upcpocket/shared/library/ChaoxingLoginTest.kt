package com.upcpocket.shared.library

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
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
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Clock

class ChaoxingLoginTest {
    private val casForm = """<form method="post"><input name="username"><input type="password" name="password">
        <input name="type" value="username_password"><input name="execution" value="e1s1">
        <input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
    private val initUrl = "https://tyrzfw.chaoxing.com/auth3/upc/cas/init?refer=https%3A%2F%2Foffice.chaoxing.com%2Ffront%2Fthird%2Fapps%2Fseat%2Findex%3FfidEnc%3De32f8fbde51f9dba%26mappId%3D4197453&mappId=4197453"
    private val casCallback = "https://tyrzfw.chaoxing.com/auth3/upc/cas/index?ticket=ST-chaoxing-fixture"
    private val passportReceive = "https://passport2-api.chaoxing.com/api/v2/casreceive?thirdinfo=abc&refer=https%3A%2F%2Foffice.chaoxing.com%2Ffront%2Fthird%2Fapps%2Fseat%2Findex%3FfidEnc%3De32f8fbde51f9dba%26mappId%3D4197453&setmain=true&casfrom=login"
    private val officeRefer = "https://office.chaoxing.com/front/third/apps/seat/index?fidEnc=e32f8fbde51f9dba&amp;mappId=4197453"

    private fun gate() = TimetableAuthorization { action -> action(); true }

    @Test fun fullChaoxingSsoFlowWithCoalescedCookiesAndJsDecoding() = runTest {
        val calls = mutableListOf<String>()
        val unencodedInitUrl = "https://tyrzfw.chaoxing.com/auth3/upc/cas/init?refer=https://office.chaoxing.com/front/apps/seat/index?fidEnc=e32f8fbde51f9dba&mappId=4197453"
        val engine = MockEngine { req ->
            assertTrue(req.url.fragment.isEmpty())
            assertTrue(req.headers[HttpHeaders.UserAgent]?.contains("Mobile") == true)
            assertTrue(req.headers[HttpHeaders.AcceptLanguage]?.contains("zh-CN") == true)
            calls += "${req.method.value} ${req.url.host}${req.url.encodedPath}"
            when (calls.size) {
                1 -> respond("", HttpStatusCode.SeeOther, headersOf(HttpHeaders.Location, unencodedInitUrl))
                2 -> respond(
                    """<script>window.location.href="https:\/\/cas.upc.edu.cn\/cas\/login?service=https%3A%2F%2Ftyrzfw.chaoxing.com%2Fauth3%2Fupc%2Fcas%2Findex\u0026from=wap";</script>""",
                    headers = headersOf(
                        HttpHeaders.SetCookie,
                        listOf(
                            "casInfo=; Domain=tyrzfw.chaoxing.com; Path=/",
                            "firstReferer=https://office.chaoxing.com/front/apps/seat/index?fidEnc=e32f8fbde51f9dba&mappId=4197453; Domain=chaoxing.com; Path=/",
                        ),
                    ),
                )
                3 -> respond(casForm, headers = headersOf(HttpHeaders.SetCookie, "cas=ticket; Path=/cas"))
                4 -> {
                    assertEquals("cas=ticket", req.headers[HttpHeaders.Cookie])
                    respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, casCallback))
                }
                5 -> respond("""<script>window.location = "https://passport2-api.chaoxing.com/api/v2/casreceive?thirdinfo=abc\u0026refer=https%3A%2F%2Foffice.chaoxing.com%2Ffront%2Fthird%2Fapps%2Fseat%2Findex%3FfidEnc%3De32f8fbde51f9dba%26mappId%3D4197453\u0026setmain=true\x26casfrom=login";</script>""")
                6 -> respond(
                    "",
                    HttpStatusCode.Found,
                    headersOf(
                        HttpHeaders.Location to listOf("https://i.chaoxing.com/base"),
                        HttpHeaders.SetCookie to listOf(
                            "UID=12345; Domain=.chaoxing.com; Path=/; Expires=Wed, 21 Oct 2099 07:28:00 GMT, _d=xyz; Domain=.chaoxing.com; Path=/; HttpOnly",
                        ),
                    ),
                )
                7 -> {
                    assertTrue(req.headers[HttpHeaders.Cookie]?.contains("UID=12345") == true)
                    respond("""<form><input type="hidden" id="refer" value="$officeRefer" /></form>""")
                }
                8 -> {
                    val sent = req.headers[HttpHeaders.Cookie].orEmpty()
                    assertTrue("UID=12345" in sent && "_d=xyz" in sent)
                    respond(
                        """<html><script>var userLoginInfo = {"userInfo":{"sno":"20210101"}};</script></html>""",
                        headers = headersOf(HttpHeaders.SetCookie, "oa_uid=123; Path=/; HttpOnly, oa_deptid=456; Path=/"),
                    )
                }
                else -> error("unexpected call: $calls")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = ChaoxingLoginRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val token = assertNotNull(repo.completeSavedLogin(login, "20210101", "pass", gate()).value)
            val cookie = assertNotNull(token.takeIfCurrent())
            assertTrue("UID=12345" in cookie)
            assertTrue("oa_uid=123" in cookie)
            assertTrue("oa_deptid=456" in cookie)
            assertNull(token.takeIfCurrent())
            assertEquals("ChaoxingSessionToken([redacted])", token.toString())
        } finally { client.close(); engine.close() }
    }

    @Test fun captchaChallengeFallsBackToAuthRequiredWithoutSendingPassword() = runTest {
        var posts = 0
        var calls = 0
        val engine = MockEngine { req ->
            calls++
            if (req.method == HttpMethod.Post) posts++
            when (calls) {
                1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, initUrl))
                2 -> respond("""<script>window.location="${CasService.CHAOXING.loginUrl}";</script>""")
                3 -> respond(casForm + "<div>验证码</div>")
                else -> error("unexpected call")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = ChaoxingLoginRepository(SchoolHttp(client), Clock.System)
            val result = repo.completeSavedLogin(repo.beginLogin(), "user", "pass", gate())
            assertEquals(PocketError.AUTH_REQUIRED, result.error)
            assertEquals(0, posts)
        } finally { client.close(); engine.close() }
    }

    @Test fun disallowedRedirectHostIsRejectedWithoutFetching() = runTest {
        var calls = 0
        val engine = MockEngine {
            calls++
            when (calls) {
                1 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://evil.invalid/auth"))
                else -> error("disallowed host fetched")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = ChaoxingLoginRepository(SchoolHttp(client), Clock.System)
            assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "user", "pass", gate()).error)
            assertEquals(1, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun midFlightRevocationReturnsSupersededAndBurnsToken() = runTest {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val engine = MockEngine {
            calls++
            entered.complete(Unit)
            release.await()
            respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, initUrl))
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = ChaoxingLoginRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val authorization = gate()
            val pending = async { repo.completeSavedLogin(login, "user", "pass", authorization) }
            entered.await()
            authorization.revoke()
            release.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, pending.await().error)
            assertEquals(1, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun tokenCannotBeClaimedAfterCancellationOrRevocation() = runTest {
        val login = ChaoxingLogin()
        val authorization = gate()
        login.bindAuthorization(authorization)
        val token = ChaoxingSessionToken("UID=1; oa_uid=2", login, authorization)
        authorization.revoke()
        assertNull(token.takeIfCurrent())
        assertNull(token.takeIfCurrent())
    }
}
