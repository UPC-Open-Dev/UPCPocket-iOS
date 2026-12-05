package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.TIMETABLE_LOGIN_URL
import io.ktor.http.Url
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class TimetablePasswordFormTest {
    private val page = Url(TIMETABLE_LOGIN_URL)
    private val form = """<form method="post">
        <input type="text" name="username"><input type="password" name="password">
        <input type="hidden" name="type" value="username_password">
        <input type="hidden" name="_eventId" value="submit">
        <input type="hidden" name="execution" value="e1s1">
        <input type="submit" name="submit" value="登录">
        </form>"""

    @Test fun ordinaryForm() {
        val parsed = assertNotNull(parseTimetablePasswordForm(form, page))
        assertEquals(page, parsed.action)
        assertEquals("e1s1", parsed.execution)
        assertEquals("登录", parsed.submit)
        assertEquals("登录", assertNotNull(parseTimetablePasswordForm(form.replace("<input type=\"submit\" name=\"submit\" value=\"登录\">", ""), page)).submit)
    }

    @Test fun ignoresInactiveExamplesAndOrdinaryScripts() {
        val html = "<!-- " + form + " -->" +
            "<script>const selector = '#captchaParent';</script>" +
            "<template>" + form + "</template>" +
            "<noscript>" + form + "</noscript>" + form
        assertNotNull(parseTimetablePasswordForm(html, page))
        assertNull(parseTimetablePasswordForm("<template>" + form + "</template>", page))
    }

    @Test fun acceptsDocumentedOrdinaryShapeAndRejectsActiveChallenges() {
        val ordinary = form.replace("type=\"text\" name=\"username\"", "name=\"username\"")
            .replace("type=\"hidden\" name=\"type\"", "name=\"type\"")
            .replace("type=\"hidden\" name=\"_eventId\"", "type=\"text\" name=\"_eventId\"")
            .replace("type=\"hidden\" name=\"execution\"", "name=\"execution\"")
        val placeholder = "<div id='captchaParent' style='display:none'></div>"
        val selector = "<script>const selector = '#captchaParent';</script>"
        assertNotNull(parseTimetablePasswordForm("<!-- interface -->" + ordinary + placeholder + selector, page))
        assertNull(parseTimetablePasswordForm(ordinary + placeholder.replace("none", "block"), page))
        assertNull(parseTimetablePasswordForm(ordinary + placeholder.replace("</div>", "<input name='captcha'></div>"), page))
        assertNull(parseTimetablePasswordForm(ordinary + "<script>document.querySelector('#captchaParent').style.display='block';</script>", page))
        assertNull(parseTimetablePasswordForm(ordinary + "<input name='smsCode'>", page))
        assertNull(parseTimetablePasswordForm(ordinary.replace("</form>", placeholder + "</form>"), page))
    }

    @Test fun rejectsActiveOrAmbiguousMetadata() {
        val bad = listOf(
            "<meta http-equiv='refresh' content='0;url=/cas/step-two'>",
            "<meta HTTP-EQUIV='content-security-policy' content='default-src self'>",
            "<meta http-equiv=refresh content='0;url=/cas/step-two'>",
            "<meta name='x' name='y'>", "<meta http-equiv>", "<meta name='broken'",
        )
        bad.forEach { assertNull(parseTimetablePasswordForm("<head>$it</head>" + form, page), it) }
        assertNotNull(parseTimetablePasswordForm("<head><meta charset='utf-8'><meta name='viewport' content='width=device-width'></head>" + form, page))
        assertNotNull(parseTimetablePasswordForm("<!-- <meta http-equiv='refresh'> -->" + form, page))
    }

    @Test fun rejectsActiveEmbedsAndSecondFactorMarkers() {
        val rejected = listOf(
            "<iframe src='/cas/mfa' title='双因子身份验证'></iframe>",
            "<IFRAME src='/ordinary'></IFRAME>", "<frame src='/ordinary'>",
            "<frameset></frameset>", "<object data='/ordinary'></object>",
            "<embed src='/ordinary'>", "<applet></applet>",
            "<p>双因子身份验证</p>", "<p>MFA</p>", "<p>two-factor authentication</p>",
        )
        for (item in rejected) {
            assertNull(parseTimetablePasswordForm(item + form, page), item)
            assertNull(parseTimetablePasswordForm(form + item, page), item)
            assertNull(parseTimetablePasswordForm(form.replace("</form>", item + "</form>"), page), item)
        }
        assertNotNull(parseTimetablePasswordForm("<!-- <iframe src='/cas/mfa'></iframe> -->" + form, page))
    }

    @Test fun rejectChallengesAndAmbiguity() {
        val cases = listOf(
            form + "<div>验证码</div>", form + form,
            form + "<p>请完成滑块验证</p>",
            form + "<script>document.forms[0].onsubmit = function(){return false}</script>",
            form + "<script src='/cas/assets/login.js'></script>",
            form + "<script>const harmless = 1;</script>",
            "<body onload='changeForm()'>" + form + "</body>",
            form + "<script>showCaptcha()</script>",
            "<base href='https://evil.example/'>" + form,
            "<div hidden>" + form + "</div>",
            "<fieldset disabled>" + form + "</fieldset>",
            "<div style='display:none'>" + form + "</div>",
            "<script>" + form,
            form + "<input type=\"text\" name=\"other\">",
            form.replace("</form>", "<input type=\"text\" name=\"otp\"></form>"),
            form.replace("name=\"username\"", "name=\"username\" name=\"username\""),
            form.replace("value=\"username_password\"", "value=\"username_smstoken\""),
            form.replace("value=\"e1s1\"", "value=\"\""),
            form.replace("method=\"post\"", "method=\"get\""),
            form.replace("<form method=\"post\"", "<form method=\"post\" action=\"https://evil.example/cas/login\""),
            form.replace("</form>", "<button type=\"submit\">登录</button></form>"),
        )
        cases.forEach { assertNull(parseTimetablePasswordForm(it, page), it) }
    }
}
