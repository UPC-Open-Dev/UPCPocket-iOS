package com.upcpocket.shared.network

import io.ktor.http.Parameters
import io.ktor.http.Url

/** The legacy HTTP spelling is accepted only at these service-specific handoffs. */
internal fun campusHop(service: CasService, base: Url, raw: String, jwxtHsts: Boolean): Url? {
    if (service !in setOf(CasService.JWXT, CasService.SHIGUANG) || raw.length > 8192 ||
        raw.any { it <= ' ' || it == '\\' || it == '\u007f' } || '#' in raw || raw.startsWith("//")) return null
    val absolute = when {
        raw.startsWith("https://", true) || raw.startsWith("http://", true) -> raw
        raw.startsWith('/') -> "https://${service.host}$raw"
        raw.startsWith('?') -> "https://${service.host}${base.encodedPath}$raw"
        else -> return null
    }
    val http = absolute.startsWith("http://", true)
    if (http && service == CasService.JWXT && !jwxtHsts) return null
    // Reject explicit ports for Shiguang; JWXT permits only scheme-default ports.
    val authority = absolute.substringAfter("://").substringBefore('/').substringBefore('?')
    if (authority.contains('@')) return null
    if (service == CasService.SHIGUANG && ':' in authority) return null
    if (service == CasService.JWXT && ':' in authority && !authority.endsWith(if (http) ":80" else ":443")) return null
    val rest = absolute.substringAfter("://").substring(authority.length)
    val secure = if (http) "https://" + authority.removeSuffix(":80") + rest else absolute
    val url = parseLoginUrl(secure) ?: return null
    if (!url.host.equals(service.host, true) || url.fragment.isNotEmpty()) return null
    val p = url.parameters
    if (url.encodedPath == service.callback && !p.isEmpty()) return url.takeIf(service::isCallback)
    if (service == CasService.JWXT) {
        if (url.encodedPath in setOf("/sso.jsp", "/jsxsd/framework/xsMainV.htmlx") && p.isEmpty()) return url
        if (url.encodedPath == "/jsxsd/xk/LoginToXk" && p.names() == setOf("method", "ticket1") &&
            p.names().all { p.getAll(it)?.size == 1 && !p[it].isNullOrEmpty() && p[it]!!.length <= 4096 }) return url
    } else {
        if (url.encodedPath in setOf("/", "/index.jsp", "/web/index.html", "/actvMng/actvMngFront!jumpActvCampListPageForWeb.action") && p.isEmpty()) return url
        if (url.encodedPath == "/sysmng/login!loginByUserNoForCas.action" && p.names() == setOf("userName") &&
            p.getAll("userName")?.size == 1 && !p["userName"].isNullOrBlank() && p["userName"]!!.length <= 4096) return url
    }
    return null
}

internal fun campusCallback(service: CasService, raw: String, jwxtHsts: Boolean): Url? {
    if (!raw.startsWith("http://", true) && !raw.startsWith("https://", true)) return null
    val base = parseLoginUrl("https://${service.host}/") ?: return null
    return campusHop(service, base, raw, jwxtHsts)?.takeIf(service::isCallback)
}

// A conservative text signal; callers must still reject unknown landing structures.
private val campusVerificationInstruction = Regex(
    """captcha|verification|verifycode|second.?factor|otp|\bmfa\b|验证码|二次验证|滑块|扫码|\bverify\b[^<>\r\n]{0,80}\bidentity\b|\btwo[\s-]*step\s+authentication\b|手工校验|人工校验""",
    RegexOption.IGNORE_CASE,
)
private val campusVerificationSignals = Regex("登录|认证|密码|校验|验证|拒绝|失败|锁定|异常|challenge|login|password|denied|error", RegexOption.IGNORE_CASE)
internal fun isCampusVerificationPage(body: String): Boolean =
    campusVerificationInstruction.containsMatchIn(body) || campusVerificationSignals.containsMatchIn(body)

// These are deliberately tiny recognizers, not a JavaScript evaluator. Any unknown
// script or ambiguous HTML returns null before a credential or business request.
internal fun campusLiteralScript(body: String, statement: Regex, allowJwxtLanguage: Boolean = false): String? {
    if (body.length > 2 * 1024 * 1024 || "<!--" in body || "-->" in body || "<![CDATA[" in body ||
        campusVerificationInstruction.containsMatchIn(body)) return null
    var i = 0
    var result: String? = null
    while (i < body.length) {
        if (body[i] != '<') { i++; continue }
        var j = i + 1
        var quote: Char? = null
        while (j < body.length) {
            val c = body[j]
            if (quote != null) { if (c == '<') return null; if (c == quote) quote = null }
            else if (c == '\'' || c == '"') quote = c
            else if (c == '>') break
            else if (c == '<') return null
            j++
        }
        if (j == body.length || quote != null) return null
        val tag = body.substring(i, j + 1)
        val name = Regex("^<\\s*/?\\s*([A-Za-z][A-Za-z0-9:-]*)").find(tag)?.groupValues?.get(1)?.lowercase()
        if (name in setOf("template", "noscript", "textarea", "title", "style", "xmp", "plaintext", "noembed", "noframes", "iframe", "object", "embed", "svg", "math", "form", "input", "button")) return null
        if (Regex("\\bon[a-z]+\\s*=|http-equiv\\s*=", RegexOption.IGNORE_CASE).containsMatchIn(tag)) return null
        if (name == "script") {
            val standard = Regex("""<script\s*(?:type\s*=\s*['"](?:text|application)/javascript['"]\s*)?>""", RegexOption.IGNORE_CASE).matches(tag)
            val jwxtLanguage = allowJwxtLanguage && Regex("""<script\s+languge\s*=\s*(['"])[A-Za-z]{10}\1\s*>""", RegexOption.IGNORE_CASE).matches(tag)
            if ((!standard && !jwxtLanguage) || result != null) return null
            val closing = Regex("</script\\s*>", RegexOption.IGNORE_CASE).find(body, j + 1) ?: return null
            val text = body.substring(j + 1, closing.range.first)
            val match = statement.matchEntire(text.trim()) ?: return null
            result = match.groupValues[2].replace("&amp;", "&")
            i = closing.range.last + 1
        } else {
            if (tag.startsWith("</", true) && name == "script") return null
            i = j + 1
        }
    }
    return result
}

private val jwxtNavigation = Regex("""(?:window\s*\.\s*)?location(?:\s*\.\s*href)?\s*=\s*(['"])([^'"\\\r\n]+)\1\s*;?""")
private val shiguangNavigation = Regex("""var\s+pcRedirectUrl\s*=\s*(['"])([^'"\\\r\n]+)\1\s*;?""")

internal fun campusJwxtLogin(response: TimetableLoginResponse): Url? {
    if (response.status != 200) return null
    val raw = campusLiteralScript(response.body, jwxtNavigation, allowJwxtLanguage = true) ?: return null
    return parseLoginUrl(raw)?.takeIf(CasService.JWXT::isLogin)
}

/** Returns a literal only; the caller must still apply campusHop and its second-stage policy. */
internal fun campusShiguangRedirect(body: String): String? {
    val raw = campusLiteralScript(body, shiguangNavigation) ?: return null
    val base = parseLoginUrl("https://dekt.upc.edu.cn/") ?: return null
    val target = campusHop(CasService.SHIGUANG, base, raw, false) ?: return null
    return raw.takeIf { target.encodedPath == "/sysmng/login!loginByUserNoForCas.action" }
}

internal enum class JwxtRead(
    val path: String,
    val formFields: Set<String> = emptySet(),
    val optionalFields: Set<String> = emptySet(),
    val allowsGet: Boolean = formFields.isEmpty(),
    val queryFields: Set<String> = emptySet(),
) {
    IDENTITY("/jsxsd/grxx/xsxx"),
    ARRANGEMENT_OPTIONS("/jsxsd/xsks/xsksap_query"),
    ARRANGEMENTS("/jsxsd/xsks/xsksap_list", setOf("xnxqid", "xqlb", "xqlbmc")),
    IN_CLASS_OPTIONS("/jsxsd/xsks/xsstk_query"),
    IN_CLASS("/jsxsd/xsks/xsstk_list", setOf("xnxqid", "xqlb", "xqlbmc")),
    LEVEL("/jsxsd/kscj/djkscj_list"),
    DEFERRED_OPTIONS("/jsxsd/kscj/hksq_query"),
    DEFERRED("/jsxsd/kscj/hksq_list", setOf("xnxqid", "kch", "iswfmes")),
    MAKEUP_STATUS("/jsxsd/kscj/bkbm_query"),
    GRADE_OPTIONS("/jsxsd/kscj/cjcx_query"),
    GRADE_LIST("/jsxsd/kscj/cjcx_list", setOf("kksj", "kcxz", "kcsx", "kcmc", "xsfs", "sfxsbcxq1", "sfxsbcxq", "mold")),
    GRADE_DETAIL("/jsxsd/kscj/pscj_list.do", queryFields = setOf("xs0101id", "jx0404id", "cj0708id", "zcj")),
    PLAN_EXECUTION("/jsxsd/pyfa/pyfa_query"),
    PLAN_COMPLETION_INDEX("/jsxsd/xxwcqk/xxwcqk_idxOnkcz_10425.do"),
    PLAN_COMPLETION("/jsxsd/xxwcqk/xxwcqkOnkcz_10425.do", setOf("ndzydm", "jx0301zxjhid"), setOf("nj", "yxdm")),
    TIMETABLE("/jsxsd/xskb/xskb_list.do", setOf("cj0701id", "zc", "demo", "xnxq01id", "sfFD", "wkbkc", "kbjcmsid"), allowsGet = true),
    CALENDAR("/jsxsd/jxzl/jxzl_query", setOf("xnxq01id", "xqt"), allowsGet = true),
    SELECTION_OPTIONS("/jsxsd/xkgl/xsxkjgcx"),
    SELECTION_LIST("/jsxsd/xkgl/loadXsxkjgList", setOf("xnxqid")),
    PRE_SELECTION_OPTIONS("/jsxsd/xkgl/xsyxcx"),
    PRE_SELECTION_LIST("/jsxsd/xkgl/loadYxxkList", setOf("xnxqid")),
    TEACHING_OPTIONS("/jsxsd/xkgl/skjhQuery.do"),
    TEACHING_LIST("/jsxsd/xkgl/skjhxx", setOf("xnxqid", "kkyx", "kcmc", "skjs")),
    CLASSROOM_OPTIONS("/jsxsd/kbcx/kbxx_classroom"),
    CLASSROOM_BUILDINGS("/jsxsd/kbcx/getJxlByAjax", setOf("xqid")),
    CLASSROOM_PERIODS("/jsxsd/kbxx/initJc", queryFields = setOf("xnxq", "kbjcmsid")),
    CLASSROOM_GRID("/jsxsd/kbcx/kbxx_classroom_ifr", setOf(
        "xnxqh", "kbjcmsid", "xqid", "jzwid", "skyx", "jxlvalue", "skjsid", "skjs", "jsid",
        "zc1", "zc2", "skxq1", "skxq2", "jc1", "jc2",
    )),
    GRADUATION("/jsxsd/bygl/bygl_ckxsList"),
    WARNINGS("/jsxsd/xsxj/xsyjxx.do"),
    STATUS_CHANGES("/jsxsd/xsxj/xsydxx.do"),
    ANNOUNCEMENTS("/jsxsd/ggly/ysgg_query", setOf("pageIndex"), allowsGet = true),
    MESSAGES("/jsxsd/ggly/xxtz_query", setOf("pageIndex"), allowsGet = true),
    LEAVES("/jsxsd/ggly/ysly_query", setOf("pageIndex"), allowsGet = true),
}

internal fun campusReadAllowed(service: CasService, path: String, parameters: Parameters, form: Parameters?): Boolean {
    fun exact(p: Parameters, allowed: Set<String>) = p.names().all { it in allowed && p.getAll(it)?.size == 1 && (p[it]?.length ?: 0) <= 4096 }
    if (service == CasService.JWXT) {
        val endpoint = JwxtRead.entries.firstOrNull { it.path == path } ?: return false
        val queryFields = endpoint.queryFields
        if (parameters.names() != queryFields || !exact(parameters, queryFields)) return false
        if (form == null) return endpoint.allowsGet
        val fields = endpoint.formFields
        if (fields.isEmpty() || !form.names().containsAll(fields) || !exact(form, fields + endpoint.optionalFields)) return false
        fun blank(vararg names: String) = names.all { form[it] == "" }
        return when (endpoint) {
            JwxtRead.DEFERRED -> blank("kch", "iswfmes")
            JwxtRead.GRADE_LIST -> form["sfxsbcxq1"] == "1" && blank("kcxz", "kcsx", "kcmc", "sfxsbcxq", "mold")
            JwxtRead.TIMETABLE -> form["sfFD"] == "1" && blank("cj0701id", "demo", "wkbkc", "kbjcmsid")
            JwxtRead.CALENDAR -> form["xnxq01id"] == form["xqt"]
            JwxtRead.TEACHING_LIST -> blank("kkyx", "kcmc", "skjs")
            JwxtRead.CLASSROOM_GRID -> blank("skyx", "jxlvalue", "skjsid", "skjs", "jsid")
            JwxtRead.ANNOUNCEMENTS, JwxtRead.MESSAGES, JwxtRead.LEAVES -> form["pageIndex"]?.toIntOrNull() in 2..1000
            else -> true
        }
    }
    if (service != CasService.SHIGUANG || form != null) return false
    return when (path) {
        "/actvMng/actvMngFront!jumpActvCampListPageForWeb.action" -> exact(parameters, setOf("page", "oper", "searchWord")) && parameters["page"]?.toIntOrNull()?.let { it in 1..5000 } == true && parameters["oper"] == "1" && (parameters["searchWord"]?.length ?: 0) <= 40
        "/actvMng/actvMngFront!jumpActvCampViewPageForWeb.action", "/actvMng/actvMngFront!jumpSocialPracticeViewPageForWeb.action" -> parameters.names() == setOf("actvModel.activityId") && exact(parameters, parameters.names()) && Regex("[0-9]{1,20}").matches(parameters["actvModel.activityId"] ?: "")
        else -> false
    }
}
