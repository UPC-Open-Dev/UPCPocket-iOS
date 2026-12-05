package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.TIMETABLE_LOGIN_URL
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.isTimetableCasLogin
import com.upcpocket.shared.network.parseLoginUrl
import io.ktor.http.Url
import kotlinx.coroutines.test.runTest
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

    @Test fun sha256StandardVectors() {
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", sha256Text(""))
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", sha256Text("abc"))
        assertEquals("248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", sha256Text("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))
    }

    @Test fun ordinaryForm() = runTest {
        val parsed = assertNotNull(parseTimetablePasswordForm(form, page))
        assertEquals(page, parsed.action)
        assertEquals("e1s1", parsed.execution)
        assertEquals(emptyList(), parsed.assetPaths)
        assertEquals("登录", parsed.submit)
        assertEquals("登录", assertNotNull(parseTimetablePasswordForm(form.replace("<input type=\"submit\" name=\"submit\" value=\"登录\">", ""), page)).submit)
    }

    @Test fun attributeReferencesAreDecodedOnlyOnce() = runTest {
        for ((raw, expected) in listOf("e1&amp;lt;s1" to "e1&lt;s1", "e1&amp;amp;s1" to "e1&amp;s1", "e1&amp;s1" to "e1&s1")) {
            val parsed = assertNotNull(parseTimetablePasswordForm(form.replace("value=\"e1s1\"", "value=\"$raw\""), page))
            assertEquals(expected, parsed.execution)
        }
        assertNull(parseTimetablePasswordForm(form.replace("value=\"e1s1\"", "value=\"e1&#60;s1\""), page))
    }

    @Test fun opaqueExecutionMayContainChallengeWordsButVisibleChallengesStillFail() = runTest {
        for (token in listOf("e1otpS1", "e1CAPTCHAs1", "e12fas1", "e1verificationS1")) {
            val pageWithToken = form.replace("value=\"e1s1\"", "value=\"$token\"")
            assertEquals(token, assertNotNull(parseTimetablePasswordForm(pageWithToken, page)).execution)
            assertNull(parseTimetablePasswordForm(pageWithToken + "<p>验证码</p>", page))
            assertNull(parseTimetablePasswordForm(pageWithToken.replace("</form>", "<input name='otp'></form>"), page))
            assertNull(parseTimetablePasswordForm(pageWithToken + "<input name='execution' value='otp'>", page))
        }
    }

    @Test fun equivalentTimetableServiceEncodingsKeepFixedBoundary() = runTest {
        for (raw in listOf(TIMETABLE_LOGIN_URL, TIMETABLE_LOGIN_URL.replace("%", "%25"))) {
            val url = assertNotNull(parseLoginUrl(raw))
            assertEquals(true, url.isTimetableCasLogin())
            assertEquals(true, CasService.TIMETABLE.isLogin(url))
            assertNotNull(parseTimetablePasswordForm(form, url))
            assertEquals(false, CasService.GRADES.isLogin(url))
            assertEquals(false, CasService.ESTATION_PERSONAL.isLogin(url))
        }
        val foreign = assertNotNull(parseLoginUrl(CasService.GRADES.loginUrl))
        assertEquals(false, CasService.TIMETABLE.isLogin(foreign))
        assertNull(parseTimetablePasswordForm(form, foreign))
    }

    @Test fun ignoresInactiveExamplesAndOrdinaryScripts() = runTest {
        val html = "<!-- " + form + " -->" +
            "<script>const selector = '#captchaParent';</script>" +
            "<template>" + form + "</template>" +
            "<noscript>" + form + "</noscript>" + form
        assertNotNull(parseTimetablePasswordForm(html, page))
        assertNull(parseTimetablePasswordForm("<template>" + form + "</template>", page))
    }

    @Test fun acceptsDocumentedOrdinaryShapeAndRejectsActiveChallenges() = runTest {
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

    @Test fun rejectsActiveOrAmbiguousMetadata() = runTest {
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

    @Test fun rejectsActiveEmbedsAndSecondFactorMarkers() = runTest {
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

    @Test fun observedProfileRequiresCompleteFingerprintsAndOnlyHiddenAuxiliaryInputs() = runTest {
        val scripts = listOf("jquery.min.js", "bootstrap.min.js", "crypto-js.js", "ase.js", "verify.js")
            .joinToString("") { "<script src='/cas/js/$it'></script>" } +
            "<script>fixture-one</script><script>fixture-two</script><script>fixture-three</script>" +
            "<script src='/cas/cas/js/init.js?t=1234567890123'></script>"
        val pageForm = """<form id="loginForm" method="post">
            <input name="username"><input type="password" name="password">
            <div style="display:none">
            <input name="type" value="username_password"><input name="execution" value="e1s1">
            <input name="_eventId" value="submit"></div>
            <input type="submit" name="submit" value="登录"></form>"""
        val hashes = mapOf(
            "fixture-one" to "85ef7f072c0164b12d22d9adf015566c75ea96abdb662ce9b0182287610eb00f",
            "fixture-two" to "f1a4620aacfceca5a2bb69177bfc61486c88409c3fd3a9cabeacbadd5dcdaea0",
            "fixture-three" to "c63106059261ba016be645a24bca50f4c8b10586117157741ba99c89a232b9c8",
        )
        suspend fun parse(input: String) = parseTimetablePasswordFormWithDigest(input, page) { hashes[it] ?: "unknown" }
        val hints = "<div id='targetSystemDescription' class='service' style='display:none'>说明</div>" +
            "<div id='captchaParent' class='form-group' style='display:none'><label><span id='captchaLabel' style='display:none'>验证码</span><div id='captchaDiv'></div></label></div>" +
            "<div id='language' style='display:none'></div><div id='pac4jUrls' style='display:none'>" +
            "<a href='clientredirect?client=first'>first</a>" +
            "<a href='clientredirect?client=second'>second</a></div>"
        val cssPaths = listOf("/cas/css/bootstrap.min.css", "/cas/css/index.css", "/cas/css/slideCaptcha.css", "/cas/css/verify.css")
        val css = cssPaths.joinToString("") { "<link rel='stylesheet' href='$it'>" }
        val html = "<!DOCTYPE html><html><head><meta charset='utf-8'><title>CAS Login</title>" + css + "<meta http-equiv='X-UA-Compatible' content='IE=edge,chrome=1'>" + scripts + "</head><body><iframe id='loginIframe'></iframe>" + pageForm + hints + "</body></html>"
        // Exercise the known-profile path on Native with text much longer than a worker stack.
        val longText = "说明".repeat(20_000)
        assertNotNull(parse(html.replace("说明</div>", longText + "</div>")))
        assertNotNull(parse(html.replace("<div id='captchaDiv'></div>", longText + "<div id='captchaDiv'></div>")))
        assertNull(parse(html.replace("说明</div>", longText + "<input name='captcha'></div>")))
        val disguised = """<section title="<div id='language' style='display:none'>" hidden data-x="</div>">""" + pageForm + "</section>"
        assertNull(parse(html.replace(pageForm, disguised)))
        assertNull(parse(html.replace(pageForm, "<section title='broken>" + pageForm + "</section>")))
        for (tag in listOf("xmp", "plaintext", "noembed", "noframes", "textarea", "title", "style")) {
            assertNull(parse(html + "<$tag><div id='language' style='display:none'>账号已被冻结</div></$tag>"), tag)
            assertNull(parse("<$tag>" + html), tag)
        }
        assertNull(parse(html.replace("<iframe id='loginIframe'></iframe>", "<iframe id='loginIframe'><div id='language' style='display:none'>账号已被冻结</div></iframe>")))
        assertNotNull(parse("<!-- <xmp> -->" + html))
        for (ambiguous in listOf(
            "<!--><p>账号已被冻结</p><!-- -->", "<!---><p>账号已被冻结</p><!-- -->",
            "<!-- a --!><p>账号已被冻结</p><!-- -->", "<!-- a <!-- nested -->",
            "<p>&#x8d26;&#x53f7;&#x5df2;&#x51bb;&#x7ed3;</p>",
            "<p>&#36134;&#21495;&#24050;&#20923;&#32467;</p>", "<p>&#x8d26</p>", "<p>&copy</p>",
            "<p aria-hidden='&#116;rue'>提示</p>", "<title>CAS <b>Login</b></title>",
            "<title>CAS &amp; Login</title>", "<title>unterminated",
        )) assertNull(parse(html + ambiguous), ambiguous)
        val parsed = assertNotNull(parse(html))
        assertEquals(cssPaths + listOf("/cas/js/jquery.min.js", "/cas/js/bootstrap.min.js", "/cas/js/crypto-js.js", "/cas/js/ase.js", "/cas/js/verify.js", "/cas/cas/js/init.js?t=1234567890123"), parsed.assetPaths)
        // Real hashing must reject our invented inline bodies, never confuse fixtures with the published scripts.
        assertNull(parseTimetablePasswordForm(html, page))
        for (rejected in listOf(
            html + "<textarea form='loginForm' name='proof' required='required'></textarea>",
            html + "<button form='loginForm' formaction='https://fixture.invalid/'>continue</button>",
            html + "<select name='extra'></select>",
            "<dialog>" + html + "</dialog>",
            "<details>" + html + "</details>",
            "<div class='container d-md-none'>" + html + "</div>",
            "<div class='invisible'>" + html + "</div>",
            html + "<div>账号已被冻结</div>",
            html + "<div class='error'>身份认证被拒绝，请勿重试</div>",
            html + "<div class='errors'>错误</div>",
            html + "<div class='alert-danger'>错误</div>",
            html + "<div class='invalid-feedback'>错误</div>",
            html + "<div role='alert'>错误</div>",
            html + "<div>身份认证未通过</div>",
            html + "<div>账户已停用</div>",
            html.replace("fixture-two", "unknown"),
            html.replace("fixture-one", "<!--\nglobalThis.syntheticVerificationTriggered=1;\n-->\nfixture-one"),
            html.replace("name=\"username\"", "name=\"user<!--x-->name\""),
            html.replace("/cas/css/verify.css", "/cas/css/unknown.css"),
            html.replace("rel='stylesheet'", "rel='stylesheet' media='screen'"),
            html.replace("/cas/css/slideCaptcha.css", "/cas/css/slideCaptcha.css?changed=1"),
            html + "<style>#loginForm{display:none}</style><div>扫码登录</div>",
            "<div style='opacity:0'>" + html + "</div>",
            "<div inert='inert'>" + html + "</div>",
            html + "<div>登录请求已被拒绝，请稍后重试</div>",
            html + "<div id='qrLogin'>请切换其他登录方式</div>",
            html.replace("method=\"post\"", "method=\"post\" novalidate='novalidate'"),
            html.replace("name=\"submit\"", "name=\"submit\" formtarget='_blank'"),
            html.replace("name=\"username\"", "name=\"username\" required='required'"),
            html.replace("name=\"submit\"", "name=\"submit\" formmethod='get'"),
            html.replace("name=\"username\"", "name=\"username\" pattern='[0-9]+'"),
            html.replace("/cas/js/verify.js", "/cas/js/unknown.js"),
            html.replace("t=1234567890123", "t=123"),
            html + "<script>unexpected</script>",
            html + "<div></div>".repeat(257),
            html.replace("<script>fixture-three</script><script src='/cas/cas/js/init.js?t=1234567890123'></script>", "<script src='/cas/cas/js/init.js?t=1234567890123'></script><script>fixture-three</script>"),
            html.replace("X-UA-Compatible", "refresh"),
            html.replace("IE=edge,chrome=1", "0;url=https://fixture.invalid"),
            html.replace("id='loginIframe'", "id='loginIframe' src='https://fixture.invalid'"),
            html.replace("</iframe>", "<form method='post'></form></iframe>"),
            html.replace("id='captchaDiv'></div>", "id='captchaDiv'><input name='otp'></div>"),
            html.replace("clientredirect?client=first", "https://fixture.invalid/cas/clientredirect?client=first"),
            html.replace("<label>", "<label onclick='x()'>"),
            html.replace("</label>", "<input name='otp'></label>"),
            html.replace("<label>", "<label><iframe src='/mfa'></iframe>"),
            html.replace("<label>", "<label><label>extra</label>"),
            html.replace("clientredirect?client=first", "../clientredirect?client=first"),
            html.replace("clientredirect?client=first", "//fixture.invalid/cas/clientredirect?client=first"),
            html.replace("clientredirect?client=first", "clientredirect#unsafe"),
            html + "<iframe src='/cas/mfa'></iframe>",
            html + "<p>验证码</p>",
            html.replace("<span id='captchaLabel'", "<input name='otp'><span id='captchaLabel'"),
            html.replace("<span id='captchaLabel'", "<iframe src='/cas/mfa'></iframe><span id='captchaLabel'"),
            html.replace("id='captchaLabel'", "id='unknownLabel'"),
            html.replace("class='form-group'", "class='unverified'"),
            html.replace("id='language' style='display:none'", "id='language' style='display:block'"),
            html.replace("id='pac4jUrls' style='display:none'", "id='pac4jUrls' style='display:none'><a href='/'>sign in</a></div><div id='other' style='display:none'"),
            html.replace("<input name=\"execution\"", "<input name=\"captcha\""),
            html.replace("<input type=\"password\" name=\"password\">", "<input type=\"password\" name=\"password\" style=\"display:none\">"),
            html.replace("<input name=\"username\">", "<input name=\"username\" hidden='hidden'>"),
            html.replace("<form id=\"loginForm\"", "<form id=\"other\""),
            html.replace("method=\"post\"", "method=\"post\" action=\"https://fixture.invalid/\""),
            html.replace("<div style=\"display:none\">", "<div style=\"display:none\"><input name=\"otp\">"),
        )) assertNull(parse(rejected), rejected)
    }

    @Test fun rejectChallengesAndAmbiguity() = runTest {
        val cases = listOf(
            form + "<div>验证码</div>", form + form,
            form + "<textarea form='loginForm' name='proof' required='required'></textarea>",
            form + "<button form='loginForm' formaction='https://fixture.invalid/'>continue</button>",
            form + "<select name='extra'></select>",
            "<dialog>" + form + "</dialog>", "<details>" + form + "</details>",
            "<div class='d-none'>" + form + "</div>", "<div class='hidden'>" + form + "</div>",
            "<div inert='inert'>" + form + "</div>", form + "<div>账号已被冻结</div>",
            form + "<div class='error'>身份认证被拒绝，请勿重试</div>",
            form + "<div class='alert-danger'>错误</div>", form + "<div role='alert'>错误</div>",
            form + "<div>身份认证未通过</div>",
            form + "<div>账户已锁定</div>", form + "<div>账号已停用</div>",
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
