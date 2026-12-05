package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.TIMETABLE_LOGIN_URL
import io.ktor.http.Url
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import platform.Foundation.NSThread
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TimetableNativeBackgroundTest {
    @Test fun nearLimitKnownProfileOnBackgroundWorker() = runBlocking {
        withContext(Dispatchers.Default) {
            assertFalse(NSThread.isMainThread)
            val scripts = listOf("jquery.min.js", "bootstrap.min.js", "crypto-js.js", "ase.js", "verify.js")
                .joinToString("") { "<script src='/cas/js/$it'></script>" } +
                "<script>one</script><script>two</script><script>three</script>" +
                "<script src='/cas/cas/js/init.js?t=1234567890123'></script>"
            val css = listOf("bootstrap.min.css", "index.css", "slideCaptcha.css", "verify.css")
                .joinToString("") { "<link rel='stylesheet' href='/cas/css/$it'>" }
            val form = """<form id="loginForm" method="post"><input name="username"><input type="password" name="password"><div style="display:none"><input name="type" value="username_password"><input name="execution" value="e1s1"><input name="_eventId" value="submit"></div></form>"""
            val hashes = mapOf(
                "one" to "85ef7f072c0164b12d22d9adf015566c75ea96abdb662ce9b0182287610eb00f",
                "two" to "f1a4620aacfceca5a2bb69177bfc61486c88409c3fd3a9cabeacbadd5dcdaea0",
                "three" to "c63106059261ba016be645a24bca50f4c8b10586117157741ba99c89a232b9c8",
            )
            val prefix = "<!DOCTYPE html><html><head><meta charset='utf-8'><title>CAS Login</title>" + css + scripts + "</head><body>" + form + "<div id='targetSystemDescription' class='service' style='display:none'>"
            val suffix = "</div>"
            val html = prefix + "x".repeat(256 * 1024 - prefix.length - suffix.length - 128) + suffix
            assertTrue(html.length >= 256 * 1024 - 128)
            suspend fun parse(value: String) = parseTimetablePasswordFormWithDigest(value, Url(TIMETABLE_LOGIN_URL)) { hashes[it] ?: "unknown" }
            assertNotNull(parse(html))
            assertNull(parse(html.removeSuffix(suffix) + "<input name='captcha'>" + suffix))
            assertNull(parse(html + "x".repeat(256)))
            val page = "<!DOCTYPE html><html><head><meta charset='utf-8'><title>CAS Login</title>" + css + scripts + "</head><body>" + form + "</body></html>"
            assertNotNull(parse(page))
            val token = "x".repeat(60_000) + "otp2fa"
            assertTrue(assertNotNull(parse(page.replace("value=\"e1s1\"", "value=\"$token\""))).execution == token)
            assertNull(parse(page + "<!--><p>账号已被冻结</p><!-- -->"))
            assertNull(parse(page + "<p>&#x8d26;&#x53f7;&#x5df2;&#x51bb;&#x7ed3;</p>"))
            val iframePrefix = css + scripts + form + "<iframe id='loginIframe'>"
            val iframeSuffix = "</iframe>"
            val longIframe = iframePrefix + "x".repeat(256 * 1024 - iframePrefix.length - iframeSuffix.length - 128) + iframeSuffix
            assertNull(parse(longIframe))
        }
    }
}
