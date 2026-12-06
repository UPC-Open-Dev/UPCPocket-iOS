package com.upcpocket.shared.network

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import io.ktor.http.parameters
import kotlinx.coroutines.test.runTest
import kotlin.test.assertEquals
import kotlin.test.Test
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CampusReadTest {
    @Test fun combinedSetCookieHeadersKeepExpiresAndRejectForeignCookies() {
        val first = "session=fixture; Expires=Wed, 21 Oct 2037 07:28:00 GMT; Path=/"
        val second = "route=fixture; Path=/"
        assertEquals(listOf(first, second), splitCombinedSetCookie("$first, $second"))
        assertEquals(listOf("q=\"a,b=c\"; Path=/", second), splitCombinedSetCookie("q=\"a,b=c\"; Path=/, $second"))
        assertTrue(splitCombinedSetCookie("q=\"unfinished").isEmpty())
        val jar = CasBusinessCookies(CasService.JWXT, emptyList()).applyResponse(
            listOf("$first, $second, foreign=fixture; Domain=other.invalid; Path=/"), "/sso.jsp", 0,
        )
        assertEquals(setOf("session", "route"), jar.values.map { it.name }.toSet())
        assertEquals("session=fixture; route=fixture", jar.optionalHeader("/sso.jsp", 0))
    }
    @Test fun jwxtDecodesExplicitLegacyCharsetOnReadOnlyTimetableRequests() = runTest {
        val client = HttpClient(MockEngine { request ->
            assertEquals(HttpMethod.Post, request.method)
            respond(byteArrayOf(0xd6.toByte(), 0xd0.toByte(), 0xce.toByte(), 0xc4.toByte()),
                headers = headersOf(HttpHeaders.ContentType, "text/html; charset=GBK"))
        }) { configureSchoolHttp() }
        val response = SchoolHttp(client).requestCampusRead(
            CasService.JWXT, JwxtRead.TIMETABLE.path, parameters {},
            parameters {
                append("cj0701id", "")
                append("zc", "1")
                append("demo", "")
                append("xnxq01id", "fixture")
                append("sfFD", "1")
                append("wkbkc", "")
                append("kbjcmsid", "")
            },
            "session=fixture",
        )
        assertEquals("中文", response.body)
        client.close()
    }

    @Test fun callbackIsBoundToServiceAndHsts() {
        val jw = "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-12345"
        val sg = "http://dekt.upc.edu.cn/caslogin.jsp?ticket=ST-12345"
        assertNull(campusCallback(CasService.JWXT, jw, false))
        assertNotNull(campusCallback(CasService.JWXT, jw, true))
        assertNotNull(campusCallback(CasService.SHIGUANG, sg, false))
        assertNull(campusCallback(CasService.JWXT, sg, true))
        val base = parseLoginUrl("https://dekt.upc.edu.cn/")!!
        assertEquals("https://dekt.upc.edu.cn/index.jsp", campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn/index.jsp", false)?.toString())
        assertEquals("https://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture", campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture", false)?.toString())
        assertNull(campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=a&userName=b", false))
        assertNull(campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn/index.jsp?extra=1", false))
        assertNull(campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn:80/index.jsp", false))
        assertNull(campusHop(CasService.SHIGUANG, base, "http://evil.example/index.jsp", false))
        assertNull(campusCallback(CasService.SHIGUANG, sg.replace("dekt.upc.edu.cn", "dekt.upc.edu.cn:80"), false))
        assertNull(campusCallback(CasService.SHIGUANG, "$sg&ticket=ST-12345", false))
        assertNull(campusCallback(CasService.SHIGUANG, "$sg&other=1", false))
    }
    @Test fun fixedHandoffsAndReads() {
        val base = parseLoginUrl("https://jwxt.upc.edu.cn/sso.jsp")!!
        assertNotNull(campusHop(CasService.JWXT, base, "/jsxsd/xk/LoginToXk?method=a&ticket1=b", false))
        assertNull(campusHop(CasService.JWXT, base, "/jsxsd/xk/LoginToXk?method=a&ticket1=b&ticket1=c", false))
        assertNull(campusHop(CasService.JWXT, base, "//evil.example/", true))
        assertNull(campusHop(CasService.JWXT, base, "/jsxsd/%2e%2e/sso.jsp", true))
        assertTrue(campusReadAllowed(CasService.JWXT, "/jsxsd/grxx/xsxx", parameters {}, null))
        assertFalse(campusReadAllowed(CasService.JWXT, "/jsxsd/grxx/xsxx", parameters {}, parameters {}))
        assertFalse(campusReadAllowed(CasService.JWXT, "/jsxsd/jxzl/jxzl_query", parameters {}, null))
        assertFalse(campusReadAllowed(
            CasService.JWXT, "/jsxsd/jxzl/jxzl_query", parameters {},
            parameters { append("xnxq01id", "fixture"); append("xqt", "fixture") },
        ))
        assertFalse(campusReadAllowed(CasService.SHIGUANG, "/actvMng/registration", parameters {}, null))
    }
    @Test fun bootstrapRequiresUniqueNavigation() {
        val target = CasService.JWXT.loginUrl
        fun page(body: String) = TimetableLoginResponse(200, null, emptyList(), body, true)
        assertNotNull(campusJwxtLogin(page("<script>location.href='$target'</script>")))
        assertNull(campusJwxtLogin(page("<script>location.href='$target'; location.href='$target'</script>")))
        assertNull(campusJwxtLogin(page("<script>location.href='https://evil.example/'</script>")))
    }
    @Test fun jwxtInteractivePageMustMatchSubmittedService() = runTest {
        val form = """<form method="post"><input name="username"><input type="password" name="password">
            <input name="type" value="username_password"><input name="execution" value="e1s1">
            <input name="_eventId" value="submit"><input type="submit" name="submit" value="登录"></form>"""
        val entry = parseLoginUrl("https://cas.upc.edu.cn/cas/login?service=https%3A%2F%2Fjwxt.upc.edu.cn%2Fsso.jsp")!!
        val same = "https://cas.upc.edu.cn/cas/verify?service=https%3A%2F%2Fjwxt.upc.edu.cn%2Fsso.jsp"
        val other = "https://cas.upc.edu.cn/cas/verify?service=http%3A%2F%2Fjwxt.upc.edu.cn%2Fsso.jsp"
        for ((location, expected) in listOf(same to PocketError.AUTH_REQUIRED, other to PocketError.PROTOCOL)) {
            var posts = 0
            val engine = MockEngine { request ->
                if (request.method == HttpMethod.Get) respond(form)
                else { posts++; respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, location)) }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val error = try {
                    SchoolHttp(client).submitSavedCas(CasService.JWXT, entry, "fixture", "password", { 0 }, {}, { it() }, { _, raw -> campusCallback(CasService.JWXT, raw, true) })
                    null
                } catch (failure: PocketFailure) { failure.error }
                assertEquals(expected, error)
                assertEquals(1, posts)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun shiguangHttpLiteralIsRequestedOnlyAsHttps() = runTest {
        var calls = 0
        val engine = MockEngine { request ->
            calls++
            assertEquals("https", request.url.protocol.name)
            assertEquals("dekt.upc.edu.cn", request.url.host)
            assertEquals("/sysmng/login!loginByUserNoForCas.action", request.url.encodedPath)
            respond("ok")
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val base = parseLoginUrl("https://dekt.upc.edu.cn/")!!
            val target = assertNotNull(campusHop(CasService.SHIGUANG, base, "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture", false))
            assertEquals(200, SchoolHttp(client).requestCampusHop(CasService.SHIGUANG, target, null).status)
            assertEquals(1, calls)
        } finally { client.close(); engine.close() }
    }

    @Test fun httpUpgradePreservesTicketAndUserName() {
        val shiguang = CasService.SHIGUANG
        val jwxt = CasService.JWXT
        val sgBase = parseLoginUrl("https://dekt.upc.edu.cn/")!!
        val jwBase = parseLoginUrl("https://jwxt.upc.edu.cn/sso.jsp")!!
        val sg = assertNotNull(campusCallback(shiguang, "http://dekt.upc.edu.cn/caslogin.jsp?ticket=ST-fixture:80", false))
        assertEquals("ST-fixture:80", sg.parameters["ticket"])
        val user = assertNotNull(campusHop(shiguang, sgBase, "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture:80", false))
        assertEquals("fixture:80", user.parameters["userName"])
        val jw = assertNotNull(campusCallback(jwxt, "http://jwxt.upc.edu.cn:80/sso.jsp?ticket=ST-fixture:80", true))
        assertEquals("ST-fixture:80", jw.parameters["ticket"])
        val handoff = assertNotNull(campusHop(jwxt, jwBase, "http://jwxt.upc.edu.cn:80/jsxsd/xk/LoginToXk?method=fixture%3A80&ticket1=value%3A80", true))
        assertEquals("fixture:80", handoff.parameters["method"])
        assertEquals("value:80", handoff.parameters["ticket1"])
        assertNull(campusCallback(jwxt, "http://jwxt.upc.edu.cn:80/sso.jsp?ticket=ST-fixture:80", false))
        assertNull(campusCallback(jwxt, "http://jwxt.upc.edu.cn:81/sso.jsp?ticket=ST-fixture:80", true))
        assertNull(campusCallback(shiguang, "http://dekt.upc.edu.cn:80/caslogin.jsp?ticket=ST-fixture:80", false))
    }

    @Test fun onlyActiveSoleLiteralScriptsAreAccepted() {
        val entry = CasService.JWXT.loginUrl
        fun page(body: String) = TimetableLoginResponse(200, null, emptyList(), body)
        assertNotNull(campusJwxtLogin(page("<html><body><script>window.location.href='$entry';</script></body></html>")))
        for (body in listOf(
            "<!-- location='$entry' --><p>验证码</p>",
            "<script>// location='$entry'</script>",
            "<script>/* location='$entry' */</script>",
            "<script>var text=\"location='$entry'\";</script>",
            "<template><script>location='$entry'</script></template>",
            "<textarea><script>location='$entry'</script></textarea>",
            "<div data-example=\"<script>location='$entry'</script>\"></div>",
            "<script>location='$entry'</script><p>需要验证码</p>",
            "<script>location='$entry'</script><script>other()</script>",
            "<script>if (false) location='$entry'</script>"
        )) assertNull(campusJwxtLogin(page(body)), body)
        val target = "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture:80"
        assertEquals(target, campusShiguangRedirect("<script>var pcRedirectUrl='$target';</script>"))
        for (body in listOf(
            "<!-- <script>var pcRedirectUrl='$target';</script> -->",
            "<script>// var pcRedirectUrl='$target';</script>",
            "<script>var text=\"var pcRedirectUrl='$target'\";</script>",
            "<noscript><script>var pcRedirectUrl='$target';</script></noscript>",
            "<script>var pcRedirectUrl='$target';</script><p>验证码</p>",
            "<script>var pcRedirectUrl='https://evil.example/';</script>",
            "<script>var pcRedirectUrl='$target'; var x=1;</script>",
            "<script>var pcRedirectUrl='$target';</script><script>unknown()</script>"
        )) assertNull(campusShiguangRedirect(body), body)
    }

    @Test fun jwxtAcceptsOnlyConfirmedInertLanguageAttribute() {
        val entry = CasService.JWXT.loginUrl
        fun page(body: String) = TimetableLoginResponse(200, null, emptyList(), body)
        assertNotNull(campusJwxtLogin(page("<script languge='abcdefghij'>window.location.href='$entry';</script>")))
        assertNotNull(campusJwxtLogin(page("<script languge=\"ABCDEFGHIJ\">window.location.href='$entry';</script>")))
        for (open in listOf(
            "<script languge='abcdefghi'>", "<script languge='abcdefghi1'>",
            "<script languge=abcdefghij>", "<script languge='abcdefghij\">",
            "<script languge='abcdefghij' src='https://evil.example/x.js'>",
            "<script languge='abcdefghij' onload='x()'>", "<script languge='abcdefghij' defer>",
            "<script languge='abcdefghij' type='text/javascript'>"
        )) assertNull(campusJwxtLogin(page("$open" + "window.location.href='$entry';</script>")), open)
        assertNull(campusJwxtLogin(page("<script languge='abcdefghij'>if(false)window.location.href='$entry';</script>")))
        assertNull(campusJwxtLogin(page("<script languge='abcdefghij'>window.location.href='https://evil.example/';</script>")))
        assertNull(campusShiguangRedirect("<script languge='abcdefghij'>var pcRedirectUrl='/sysmng/login!loginByUserNoForCas.action?userName=fixture';</script>"))
    }

    @Test fun javascriptIdentifiersAreCaseSensitive() {
        val entry = CasService.JWXT.loginUrl
        fun page(script: String) = TimetableLoginResponse(200, null, emptyList(), "<SCRIPT type='TEXT/JAVASCRIPT'>$script</SCRIPT>")
        assertNotNull(campusJwxtLogin(page("window.location.href='$entry';")))
        for (script in listOf("WINDOW.location.href='$entry';", "window.LOCATION.href='$entry';", "window.location.HREF='$entry';", "Location='$entry';"))
            assertNull(campusJwxtLogin(page(script)), script)
        val target = "http://dekt.upc.edu.cn/sysmng/login!loginByUserNoForCas.action?userName=fixture"
        assertEquals(target, campusShiguangRedirect("<SCRIPT>var pcRedirectUrl='$target';</SCRIPT>"))
        for (script in listOf("VAR pcRedirectUrl='$target';", "var PcRedirectUrl='$target';", "var pcredirecturl='$target';"))
            assertNull(campusShiguangRedirect("<script>$script</script>"), script)
        val result = "$CARD_ORIGIN/plat/?ticket=fixture"
        for (script in listOf("location.href='$result';", "window.location.href='$result';", "location.replace('$result');", "location.assign('$result');"))
            assertEquals(result, cardPageRedirect("<SCRIPT type='TEXT/JAVASCRIPT'>$script</SCRIPT>"), script)
        for (script in listOf("LOCATION.HREF='$result';", "WINDOW.location.href='$result';", "location.HREF='$result';", "location.REPLACE('$result');", "location.Assign('$result');"))
            assertNull(cardPageRedirect("<script>$script</script>"), script)
    }

    @Test fun explicitVerificationInstructionsAreRecognized() {
        for (body in listOf("<html>Please verify your identity</html>", "<html>VERIFY YOUR IDENTITY</html>", "<html>Two-step authentication required</html>", "<html>请按指引手工校验</html>", "<html>请输入验证码</html>", "<html>captcha challenge</html>"))
            assertTrue(isCampusVerificationPage(body), body)
        for (body in listOf("<html>Welcome</html>", "<html>系统首页</html>", "<html>Activities are available</html>"))
            assertFalse(isCampusVerificationPage(body), body)
        val entry = CasService.JWXT.loginUrl
        for (text in listOf("Please verify your identity", "Two-step authentication required", "手工校验"))
            assertNull(campusJwxtLogin(TimetableLoginResponse(200, null, emptyList(), "<script>location='$entry';</script><p>$text</p>")))
    }

}
