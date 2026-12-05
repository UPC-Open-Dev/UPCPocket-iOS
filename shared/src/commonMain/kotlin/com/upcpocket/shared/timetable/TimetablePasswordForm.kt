package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.isTimetableCasLogin
import com.upcpocket.shared.network.resolveTimetableAuthUrl
import io.ktor.http.Url

internal class TimetablePasswordForm(val action: Url, val execution: String, val submit: String)

/** Accept only a single, unambiguous ordinary password form. Everything else requires WebKit. */
internal fun parseTimetablePasswordForm(html: String, page: Url): TimetablePasswordForm? {
    if (html.length > 256 * 1024 || !page.isTimetableCasLogin()) return null
    // Comments and inert content cannot contribute a live form. Malformed delimiters fail closed.
    var visible = html
    for ((block, open, close) in inertBlocks) {
        val matches = block.findAll(visible).toList()
        if (open.findAll(visible).count() != matches.size || close.findAll(visible).count() != matches.size) return null
        // Only the exact inert selector declaration is understood; all other scripts require WebKit.
        if (open === scriptOpen && matches.any { !staticSelectorScript.matches(it.value) }) return null
        visible = block.replace(visible, "")
    }
    // Only an empty, explicitly hidden known placeholder is inert. Never remove its inputs.
    val placeholders = inactiveCaptchaPlaceholder.findAll(visible).toList()
    val rawForms = form.findAll(visible).toList()
    if (placeholders.size > 1 || placeholders.any { placeholder ->
            rawForms.any { placeholder.range.first in it.range }
        }) return null
    visible = inactiveCaptchaPlaceholder.replace(visible, "")
    if (visible.contains("<![CDATA[") || challenge.containsMatchIn(visible) ||
        baseTag.containsMatchIn(visible) || activeEmbed.containsMatchIn(visible) ||
        eventHandler.containsMatchIn(visible) || hiddenStructure.containsMatchIn(visible)) return null
    // Only well-formed metadata without http-equiv is known not to navigate.
    val metadata = meta.findAll(visible).toList()
    if (metaOpen.findAll(visible).count() != metadata.size) return null
    for (tag in metadata) {
        val metaAttrs = attributes(tag.groupValues[1]) ?: return null
        if ("http-equiv" in metaAttrs || metaAttrs.keys.any { it.startsWith("on") }) return null
    }
    val forms = form.findAll(visible).toList()
    if (forms.size != 1 || formOpen.findAll(visible).count() != 1 || formClose.findAll(visible).count() != 1) return null
    val match = forms.single()
    val attrs = attributes(match.groupValues[1]) ?: return null
    if (attrs.keys.any { it.startsWith("on") || it in setOf("hidden", "disabled", "style", "aria-hidden", "target", "enctype") }) return null
    if (!attrs["method"].equals("post", ignoreCase = true)) return null
    val action = resolveTimetableAuthUrl(page, attrs["action"] ?: page.toString()) ?: return null
    if (!action.isTimetableCasLogin()) return null
    val body = match.groupValues[2]
    if (unsupportedControl.containsMatchIn(body)) return null
    val fields = mutableMapOf<String, Pair<String, String>>()
    val inputs = input.findAll(body).toList()
    if (inputOpen.findAll(body).count() != inputs.size || inputOpen.findAll(visible).count() != inputs.size) return null
    for (item in inputs) {
        val a = attributes(item.groupValues[1]) ?: return null
        if (a.keys.any { it.startsWith("on") || it in setOf("disabled", "readonly", "hidden", "style", "form", "formaction", "multiple") }) return null
        val name = a["name"] ?: return null
        val type = a["type"]?.lowercase() ?: "text"
        if (name !in setOf("username", "password", "type", "_eventId", "execution", "submit") || fields.containsKey(name)) return null
        fields[name] = type to (a["value"] ?: "")
    }
    if (fields["username"]?.first != "text" || fields["password"]?.first != "password") return null
    if (fields["type"]?.let { it.first in setOf("text", "hidden") && it.second == "username_password" } != true ||
        fields["_eventId"]?.let { it.first in setOf("text", "hidden") && it.second == "submit" } != true) return null
    val execution = fields["execution"]?.takeIf { it.first in setOf("text", "hidden") }?.second ?: return null
    if (execution.isBlank() || execution.length > 64 * 1024 || execution.any { it <= ' ' || it == '\u007f' }) return null
    val submit = fields["submit"]?.let { if (it.first != "submit" || it.second.length > 256) return null else it.second } ?: "登录"
    return TimetablePasswordForm(action, execution, submit)
}

// Quoted attributes only; duplicates, malformed syntax, and unsupported entities fail closed.
private fun attributes(raw: String): Map<String, String>? {
    val result = mutableMapOf<String, String>()
    var offset = 0
    while (offset < raw.length) {
        while (offset < raw.length && raw[offset].isWhitespace()) offset++
        if (offset == raw.length || (raw[offset] == '/' && raw.substring(offset + 1).isBlank())) break
        val match = attribute.find(raw, offset)?.takeIf { it.range.first == offset } ?: return null
        val name = match.groupValues[1].lowercase()
        val value = decodeAttribute(match.groupValues[2].ifEmpty { match.groupValues[3] }) ?: return null
        if (result.put(name, value) != null) return null
        offset = match.range.last + 1
    }
    return result
}

private fun decodeAttribute(value: String): String? {
    val decoded = value.replace("&amp;", "&").replace("&quot;", "\"").replace("&#39;", "'")
        .replace("&lt;", "<").replace("&gt;", ">")
    // A remaining ampersand may be a URL separator, but entity-like text is ambiguous.
    if (Regex("&(?:#[0-9]+|#x[0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]+);").containsMatchIn(decoded)) return null
    return decoded
}

private val meta = Regex("<meta\\b([^>]*)>", RegexOption.IGNORE_CASE)
private val metaOpen = Regex("<meta\\b", RegexOption.IGNORE_CASE)
private val form = Regex("<form\\b([^>]*)>([\\s\\S]*?)</form\\s*>", RegexOption.IGNORE_CASE)
private val formOpen = Regex("<form\\b", RegexOption.IGNORE_CASE)
private val formClose = Regex("</form\\b", RegexOption.IGNORE_CASE)
private val input = Regex("<input\\b([^>]*)>", RegexOption.IGNORE_CASE)
private val inputOpen = Regex("<input\\b", RegexOption.IGNORE_CASE)
private val attribute = Regex("([A-Za-z_:][-A-Za-z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
private val unsupportedControl = Regex("<(?:button|select|textarea)\\b", RegexOption.IGNORE_CASE)
private val challenge = Regex("captcha|verifycode|verification|sms.?token|second.?factor|otp|\\bmfa\\b|two.?factor|multi.?factor|2fa|slider|slide.?verif|滑块|滑动验证|验证码|二次验证|双因子|双重认证|多因素|短信验证", RegexOption.IGNORE_CASE)

private val scriptOpen = Regex("<script\\b", RegexOption.IGNORE_CASE)
private val inertBlocks = listOf(
    Triple(Regex("<!--[\\s\\S]*?-->"), Regex("<!--"), Regex("-->")),
    Triple(Regex("<script\\b[^>]*>[\\s\\S]*?</script\\s*>", RegexOption.IGNORE_CASE), scriptOpen, Regex("</script\\b", RegexOption.IGNORE_CASE)),
    Triple(Regex("<template\\b[^>]*>[\\s\\S]*?</template\\s*>", RegexOption.IGNORE_CASE), Regex("<template\\b", RegexOption.IGNORE_CASE), Regex("</template\\b", RegexOption.IGNORE_CASE)),
    Triple(Regex("<noscript\\b[^>]*>[\\s\\S]*?</noscript\\s*>", RegexOption.IGNORE_CASE), Regex("<noscript\\b", RegexOption.IGNORE_CASE), Regex("</noscript\\b", RegexOption.IGNORE_CASE)),
)
private val activeEmbed = Regex("<(?:iframe|frame|frameset|object|embed|applet)\\b", RegexOption.IGNORE_CASE)
private val eventHandler = Regex("<[^>]*\\son[a-z]+\\s*=", RegexOption.IGNORE_CASE)
private val baseTag = Regex("<base\\b", RegexOption.IGNORE_CASE)
// A hidden or disabled ancestor may change whether the visible form is usable.
private val hiddenStructure = Regex("<[^>]+(?:\\s(?:hidden|disabled)(?:\\s|=|/?>)|aria-hidden\\s*=\\s*['\"]true['\"]|display\\s*:\\s*none|visibility\\s*:\\s*hidden)", RegexOption.IGNORE_CASE)

// Narrowly recognize an empty placeholder and an inert selector declaration only.
private val inactiveCaptchaPlaceholder = Regex("<div\\s+id\\s*=\\s*['\"]captchaParent['\"]\\s+style\\s*=\\s*['\"]\\s*display\\s*:\\s*none\\s*;?\\s*['\"]\\s*>\\s*</div\\s*>", RegexOption.IGNORE_CASE)
private val staticSelectorScript = Regex("<script\\s*>\\s*const\\s+selector\\s*=\\s*['\"]#captchaParent['\"]\\s*;?\\s*</script\\s*>", RegexOption.IGNORE_CASE)
