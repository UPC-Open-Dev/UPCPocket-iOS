package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.resolveTimetableAuthUrl
import io.ktor.http.Url

internal class TimetablePasswordForm(val action: Url, val execution: String, val submit: String, val assetPaths: List<String> = emptyList())

/** Accept only a single, unambiguous ordinary password form. Everything else requires WebKit. */
internal suspend fun parseTimetablePasswordForm(html: String, page: Url, service: CasService = CasService.TIMETABLE): TimetablePasswordForm? =
    parseTimetablePasswordFormWithDigest(html, page, service, ::sha256Text)

internal suspend fun parseTimetablePasswordFormWithDigest(html: String, page: Url, service: CasService = CasService.TIMETABLE, digest: suspend (String) -> String): TimetablePasswordForm? {
    if ('\u0000' in html || html.length > 256 * 1024 || html.count { it == '<' } > 1024 ||
        scriptOpen.findAll(html).take(17).count() > 16 || divOpen.findAll(html).take(257).count() > 256 ||
        !service.isLogin(page)) return null
    // Comments and inert content cannot contribute a live form. Malformed delimiters fail closed.
    var visible = removeHtmlComments(html) ?: return null
    var knownProfile = false
    val assets = mutableListOf<Pair<Int, String>>()
    for ((block, open, close) in inertBlocks) {
        val matches = block.findAll(visible).toList()
        if (open.findAll(visible).count() != matches.size || close.findAll(visible).count() != matches.size) return null
        if (open === scriptOpen && matches.any { !staticSelectorScript.matches(it.value) }) {
            if (!matchesKnownScripts(matches, digest)) return null
            val formsBeforeRemoval = form.findAll(visible).toList()
            if (formsBeforeRemoval.size != 1 || matches.any { script -> script.range.first in formsBeforeRemoval.single().range }) return null
            knownProfile = true
            for (script in matches) {
                val attrs = attributes(scriptParts.matchEntire(script.value)?.groupValues?.get(1) ?: return null) ?: return null
                attrs["src"]?.let { assets += script.range.first to it }
            }
        }
        if (open === scriptOpen) {
            var linkSurface = visible
            for (script in matches.asReversed()) {
                linkSurface = linkSurface.replaceRange(script.range, " ".repeat(script.value.length))
            }
            val links = stylesheet.findAll(linkSurface).toList()
            if (stylesheetOpen.findAll(linkSurface).count() != links.size) return null
            if (links.isNotEmpty()) {
                if (!knownProfile || links.size != knownStylesheets.size) return null
                val paths = links.map { link ->
                    val a = attributes(link.groupValues[1]) ?: return null
                    if (a.keys != setOf("rel", "href") || a["rel"] != "stylesheet") return null
                    a["href"] ?: return null
                }
                if (paths != knownStylesheets || links.any { link -> form.findAll(linkSurface).any { link.range.first in it.range } }) return null
                links.forEachIndexed { index, link -> assets += link.range.first to paths[index] }
            } else if (knownProfile) return null
            for (link in links.asReversed()) visible = visible.removeRange(link.range)
        }
        visible = block.replace(visible, "")
    }
    if (knownProfile) {
        visible = removeKnownHiddenHints(visible) ?: return null
        visible = removeEmptyLoginIframe(visible) ?: return null
    }
    // Only an empty, explicitly hidden known placeholder is inert. Never remove its inputs.
    val placeholders = inactiveCaptchaPlaceholder.findAll(visible).toList()
    val rawForms = form.findAll(visible).toList()
    if (placeholders.size > 1 || placeholders.any { placeholder ->
            rawForms.any { placeholder.range.first in it.range }
        }) return null
    visible = inactiveCaptchaPlaceholder.replace(visible, "")
    if (knownProfile) visible = unwrapAuxiliaryFields(visible) ?: return null
    // The opaque execution token can randomly contain strings such as "otp".
    // Exclude only its value from text/challenge matching; all structural and
    // field validation below still operates on the unchanged page.
    val challengeSurface = maskExecutionValue(visible) ?: return null
    if (visible.contains("<![CDATA[") || styleTag.containsMatchIn(visible) || challenge.containsMatchIn(challengeSurface) ||
        baseTag.containsMatchIn(visible) || activeEmbed.containsMatchIn(visible) ||
        eventHandler.containsMatchIn(visible) || hiddenStructure.containsMatchIn(visible) ||
        unsupportedControl.containsMatchIn(visible) || associatedControl.containsMatchIn(visible) ||
        builtInHidden.containsMatchIn(visible) || errorRole.containsMatchIn(visible) || hasHiddenClass(visible)) return null
    // Only well-formed metadata without http-equiv is known not to navigate.
    val metadata = meta.findAll(visible).toList()
    if (metaOpen.findAll(visible).count() != metadata.size) return null
    var compatibilityCount = 0
    for (tag in metadata) {
        val metaAttrs = attributes(tag.groupValues[1]) ?: return null
        val compatibility = knownProfile && metaAttrs.keys == setOf("http-equiv", "content") &&
            metaAttrs["http-equiv"].equals("X-UA-Compatible", ignoreCase = true) &&
            metaAttrs["content"] == "IE=edge,chrome=1"
        if (compatibility && ++compatibilityCount > 1) return null
        if (("http-equiv" in metaAttrs && !compatibility) || metaAttrs.keys.any { it.startsWith("on") }) return null
    }
    val forms = form.findAll(visible).toList()
    if (forms.size != 1 || formOpen.findAll(visible).count() != 1 || formClose.findAll(visible).count() != 1) return null
    val match = forms.single()
    val attrs = attributes(match.groupValues[1]) ?: return null
    if (attrs.keys.any { it !in setOf("id", "class", "name", "method", "action", "autocomplete") }) return null
    if (knownProfile && (attrs["id"] != "loginForm" || "action" in attrs)) return null
    if (!attrs["method"].equals("post", ignoreCase = true)) return null
    val action = resolveTimetableAuthUrl(page, attrs["action"] ?: page.toString()) ?: return null
    if (!service.isLogin(action)) return null
    val body = match.groupValues[2]
    val fields = mutableMapOf<String, Pair<String, String>>()
    val inputs = input.findAll(body).toList()
    if (inputOpen.findAll(body).count() != inputs.size || inputOpen.findAll(visible).count() != inputs.size) return null
    for (item in inputs) {
        val a = attributes(item.groupValues[1]) ?: return null
        if (a.keys.any { it !in setOf("name", "type", "value", "id", "class", "placeholder", "autocomplete") }) return null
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
    return TimetablePasswordForm(action, execution, submit, assets.sortedBy { it.first }.map { it.second })
}

// HTML comments are inert only outside script raw text. Do not alter bytes that
// contribute to an inline script's fingerprint.
private fun removeHtmlComments(html: String): String? {
    val out = StringBuilder(html.length)
    var offset = 0
    var inTag = false
    var quote: Char? = null
    while (offset < html.length) {
        if (!inTag && html.startsWith("<!--", offset)) {
            val end = html.indexOf("-->", offset + 4)
            if (end < 0) return null
            val body = html.substring(offset + 4, end)
            // HTML has abrupt and nested comment endings that differ from a
            // search for the next "-->". Accept only unambiguous comments.
            if (body.startsWith('>') || body.startsWith("->") || body.endsWith('-') ||
                body.contains("--")) return null
            offset = end + 3
            continue
        }
        if (!inTag && html.startsWith("-->", offset)) return null
        // These elements change how the browser tokenizes following markup. Never
        // treat their contents as live forms or removable hidden hints.
        if (!inTag && unsupportedRawTextOpen.matchAt(html, offset) != null) return null
        if (!inTag && titleOpen.matchAt(html, offset) != null) {
            // RCDATA is safe only when it cannot conceal markup or references.
            if (!html.regionMatches(offset, "<title>", 0, 7, ignoreCase = true)) return null
            val end = html.indexOf("</title>", offset + 7, ignoreCase = true)
            if (end < 0 || end - offset > 1024) return null
            val body = html.substring(offset + 7, end)
            if ('<' in body || '&' in body) return null
            out.append(html, offset, end + 8)
            offset = end + 8
            continue
        }
        if (!inTag && iframeOpen.matchAt(html, offset) != null) {
            val iframe = simpleIframe.find(html, offset)?.takeIf { it.range.first == offset } ?: return null
            if (iframe.groupValues[2].isNotBlank()) return null
            out.append(iframe.value)
            offset = iframe.range.last + 1
            continue
        }
        if (!inTag && html.regionMatches(offset, "<script", 0, 7, ignoreCase = true) &&
            scriptOpen.matchAt(html, offset) != null) {
            val script = scriptParts.find(html, offset)?.takeIf { it.range.first == offset } ?: return null
            out.append(script.value)
            offset = script.range.last + 1
            continue
        }
        if (html[offset] == '&') {
            // Browsers decode numeric and named references in text and attribute
            // values, including many without semicolons. Preserve only &amp; in
            // attributes, whose decoded ampersand cannot introduce markup.
            if (!inTag || quote == null || !html.startsWith("&amp;", offset)) return null
            out.append("&amp;")
            offset += 5
            continue
        }
        val char = html[offset++]
        out.append(char)
        if (inTag) {
            if (quote != null) {
                if (char == '<' || char == '>') return null
                if (char == quote) quote = null
            } else when (char) {
                '<' -> return null
                '\'', '"' -> quote = char
                '>' -> inTag = false
            }
        } else if (char == '<') inTag = true
    }
    if (inTag || quote != null) return null
    return out.toString()
}

// The public profile is accepted only as a complete set. A URL identifies a resource,
// not its contents; any changed inline code, extra script or attribute fails closed.
private suspend fun matchesKnownScripts(scripts: List<MatchResult>, digest: suspend (String) -> String): Boolean {
    if (scripts.size != 9) return false
    val sources = mutableListOf<String>()
    val inline = mutableListOf<String>()
    for ((index, script) in scripts.withIndex()) {
        val match = scriptParts.matchEntire(script.value) ?: return false
        val attrs = attributes(match.groupValues[1]) ?: return false
        if (attrs.keys.any { it !in setOf("src", "type") } ||
            attrs["type"]?.let { !it.equals("text/javascript", true) } == true) return false
        val body = match.groupValues[2].trim()
        val source = attrs["src"]
        if (source != null) {
            if (body.isNotEmpty() || index in 5..7) return false
            sources += source
        } else {
            if (index !in 5..7) return false
            inline += digest(body)
        }
    }
    return sources.size == 6 && sources.take(5) == knownSources &&
        initSource.matches(sources.last()) && inline == knownInlineDigests
}

// Remove only explicitly hidden, known inert hints; their bodies cannot contain
// controls, links, active markup or unexpected nested elements.
private fun removeKnownHiddenHints(html: String): String? {
    var result = html
    val captcha = (findDivs(result, allowSimpleChild = true) ?: return null).filter { captchaOpen.matches(it.open) }
    if (captcha.size > 1) return null
    if (captcha.size == 1) {
        val item = captcha.single()
        val attrs = attributes(item.groupValues[1]) ?: return null
        if (attrs.keys != setOf("id", "class", "style") || attrs["id"] != "captchaParent" ||
            attrs["class"] != "form-group" || !hiddenStyle.matches(attrs["style"] ?: "")) return null
        var body = item.groupValues[2]
        val spans = simpleSpan.findAll(body).toList()
        if (spans.size > 1) return null
        if (spans.size == 1) {
            val label = spans.single()
            val a = attributes(label.groupValues[1]) ?: return null
            if (a.keys != setOf("id", "style") || a["id"] != "captchaLabel" ||
                !hiddenStyle.matches(a["style"] ?: "")) return null
            body = body.replaceRange(label.range, "")
        }
        val children = findDivs(body) ?: return null
        if (children.size > 1) return null
        if (children.size == 1) {
            val child = children.single()
            val a = attributes(child.groupValues[1]) ?: return null
            if (a.keys.any { it !in setOf("id", "style") } || a["id"] != "captchaDiv" ||
                a["style"]?.let { !hiddenStyle.matches(it) } == true || child.groupValues[2].isNotBlank()) return null
            body = body.replaceRange(child.range, "")
        }
        val labels = simpleLabel.findAll(body).toList()
        if (labels.size > 1) return null
        body = simpleLabel.replace(body, "")
        if (body.contains('<') || body.contains('>')) return null
        result = result.replaceRange(item.range, "")
    }
    val known = mapOf("targetSystemDescription" to "service", "language" to "", "pac4jUrls" to "")
    val seen = mutableSetOf<String>()
    for (match in (findDivs(result) ?: return null).asReversed()) {
        val attrs = attributes(match.groupValues[1]) ?: continue
        val id = attrs["id"] ?: continue
        val expectedClass = known[id] ?: continue
        if (!seen.add(id) || attrs.keys.any { it !in setOf("id", "class", "style") } ||
            (attrs["class"] ?: "") != expectedClass || !hiddenStyle.matches(attrs["style"] ?: "")) return null
        var body = match.groupValues[2]
        if (id == "pac4jUrls" && body.contains('<')) {
            val links = simpleLink.findAll(body).toList()
            if (links.size != 2) return null
            for (link in links.asReversed()) {
                val linkAttrs = attributes(link.groupValues[1]) ?: return null
                val href = linkAttrs["href"] ?: return null
                if (linkAttrs.keys != setOf("href") ||
                    !(knownRedirect.matches(href) || relativeRedirect.matches(href))) return null
                body = body.replaceRange(link.range, "")
            }
        }
        if (body.contains('<') || body.contains('>')) return null
        result = result.replaceRange(match.range, "")
    }
    return result
}

private fun removeEmptyLoginIframe(html: String): String? {
    val matches = simpleIframe.findAll(html).toList()
    if (matches.size > 1) return null
    val item = matches.singleOrNull() ?: return html
    val attrs = attributes(item.groupValues[1]) ?: return null
    if (attrs != mapOf("id" to "loginIframe") || item.groupValues[2].isNotBlank()) return null
    return html.replaceRange(item.range, "")
}

// Scan div boundaries iteratively: Native's regex repetition over each character
// can exhaust the worker stack on an otherwise permitted long login response.
private data class DivMatch(val range: IntRange, val open: String, val groupValues: List<String>)

private fun findDivs(html: String, allowSimpleChild: Boolean = false): List<DivMatch>? {
    data class OpenDiv(val start: Int, val end: Int, val text: String, val attrs: String, var children: Int = 0, var simpleChildren: Boolean = true)
    val stack = mutableListOf<OpenDiv>()
    val matches = mutableListOf<DivMatch>()
    var offset = 0
    while (offset < html.length) {
        val start = html.indexOf('<', offset)
        if (start < 0) break
        var end = start + 1
        var quote: Char? = null
        while (end < html.length) {
            val c = html[end]
            if (c == '<' || (quote != null && c == '>')) return null
            if (quote != null) {
                if (c == quote) quote = null
            } else if (c == '\'' || c == '"') quote = c
            else if (c == '>') break
            end++
        }
        if (end == html.length || quote != null) return null
        val tag = divTag.matchEntire(html.substring(start, end + 1))
        offset = end + 1
        if (tag == null) continue
        if (tag.value.startsWith("</")) {
            val current = stack.removeLastOrNull() ?: return null
            val body = html.substring(current.end, start)
            val eligible = current.children == 0 || (allowSimpleChild && current.children == 1 && current.simpleChildren)
            if (eligible) matches += DivMatch(current.start..end, current.text, listOf("", current.attrs, body))
            if (stack.isNotEmpty()) {
                val parent = stack.last()
                parent.children++
                if (current.children != 0 || body.contains('<')) parent.simpleChildren = false
            }
        } else {
            stack += OpenDiv(start, end + 1, tag.value, tag.groupValues[1])
        }
    }
    if (stack.isNotEmpty()) return null
    return matches.sortedBy { it.range.first }
}

private val divTag = Regex("<div\\b([^>]*)>|</div\\s*>", RegexOption.IGNORE_CASE)
private val captchaOpen = Regex("<div\\b[^>]*\\bid\\s*=\\s*['\"]captchaParent['\"][^>]*>", RegexOption.IGNORE_CASE)
private val simpleSpan = Regex("<span\\b([^>]*)>([^<]*)</span\\s*>", RegexOption.IGNORE_CASE)
private val simpleLabel = Regex("<label\\s*>([^<]*)</label\\s*>", RegexOption.IGNORE_CASE)
private val simpleLink = Regex("<a\\b([^>]*)>([^<]*)</a\\s*>", RegexOption.IGNORE_CASE)
private val simpleIframe = Regex("<iframe\\b([^>]*)>([\\s\\S]*?)</iframe\\s*>", RegexOption.IGNORE_CASE)
private val knownRedirect = Regex("https://cas\\.upc\\.edu\\.cn/cas/clientredirect(?:\\?[^\\s#'\"<>]*)?")
private val relativeRedirect = Regex("clientredirect\\?[^\\s#'\"<>\\\\]+")
private val hiddenStyle = Regex("\\s*display\\s*:\\s*none\\s*;?\\s*", RegexOption.IGNORE_CASE)

// Only a single attribute-free div with display:none and exactly the three named
// auxiliary inputs may be unwrapped. A hidden password or challenge stays rejected.
private fun unwrapAuxiliaryFields(html: String): String? {
    val found = hiddenAuxDiv.findAll(html).toList()
    if (found.size != 1) return null
    val match = found.single()
    val inputs = input.findAll(match.groupValues[1]).toList()
    if (inputs.size != 3 || input.replace(match.groupValues[1], "").isNotBlank()) return null
    val names = inputs.map { attributes(it.groupValues[1])?.get("name") ?: return null }
    if (names.toSet() != setOf("type", "execution", "_eventId")) return null
    val forms = form.findAll(html).toList()
    if (forms.size != 1 || match.range.first !in forms.single().range) return null
    return html.replaceRange(match.range, match.groupValues[1])
}

private val scriptParts = Regex("<script\\b([^>]*)>([\\s\\S]*?)</script\\s*>", RegexOption.IGNORE_CASE)
private val hiddenAuxDiv = Regex("<div\\s+style\\s*=\\s*['\"]\\s*display\\s*:\\s*none\\s*;?\\s*['\"]\\s*>([\\s\\S]*?)</div\\s*>", RegexOption.IGNORE_CASE)
private val initSource = Regex("/cas/cas/js/init\\.js\\?t=[0-9]{13}")
private val knownSources = listOf("/cas/js/jquery.min.js", "/cas/js/bootstrap.min.js", "/cas/js/crypto-js.js", "/cas/js/ase.js", "/cas/js/verify.js")
private val knownInlineDigests = listOf(
    "85ef7f072c0164b12d22d9adf015566c75ea96abdb662ce9b0182287610eb00f",
    "f1a4620aacfceca5a2bb69177bfc61486c88409c3fd3a9cabeacbadd5dcdaea0",
    "c63106059261ba016be645a24bca50f4c8b10586117157741ba99c89a232b9c8",
)

// SHA-256 over UTF-8; Ktor's Darwin Digest implementation is unsupported.
internal fun sha256Text(text: String): String {
    val input = text.encodeToByteArray()
    val padded = ByteArray(((input.size + 9 + 63) / 64) * 64)
    input.copyInto(padded)
    padded[input.size] = 0x80.toByte()
    val bitLength = input.size.toLong() * 8
    for (i in 0..7) padded[padded.lastIndex - i] = (bitLength ushr (i * 8)).toByte()
    val h = intArrayOf(0x6a09e667, 0xbb67ae85.toInt(), 0x3c6ef372, 0xa54ff53a.toInt(),
        0x510e527f, 0x9b05688c.toInt(), 0x1f83d9ab, 0x5be0cd19)
    val w = IntArray(64)
    for (offset in padded.indices step 64) {
        for (i in 0..15) {
            val j = offset + i * 4
            w[i] = ((padded[j].toInt() and 255) shl 24) or ((padded[j + 1].toInt() and 255) shl 16) or
                ((padded[j + 2].toInt() and 255) shl 8) or (padded[j + 3].toInt() and 255)
        }
        for (i in 16..63) {
            val x = w[i - 15]; val y = w[i - 2]
            val a = x.rotateRight(7) xor x.rotateRight(18) xor (x ushr 3)
            val b = y.rotateRight(17) xor y.rotateRight(19) xor (y ushr 10)
            w[i] = w[i - 16] + a + w[i - 7] + b
        }
        var a = h[0]; var b = h[1]; var c = h[2]; var d = h[3]
        var e = h[4]; var f = h[5]; var g = h[6]; var z = h[7]
        for (i in 0..63) {
            val s1 = e.rotateRight(6) xor e.rotateRight(11) xor e.rotateRight(25)
            val t1 = z + s1 + ((e and f) xor (e.inv() and g)) + sha256Constants[i] + w[i]
            val s0 = a.rotateRight(2) xor a.rotateRight(13) xor a.rotateRight(22)
            val t2 = s0 + ((a and b) xor (a and c) xor (b and c))
            z = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d
        h[4] += e; h[5] += f; h[6] += g; h[7] += z
    }
    return h.joinToString("") { it.toUInt().toString(16).padStart(8, '0') }
}

private val sha256Constants = longArrayOf(
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
).map { it.toInt() }.toIntArray()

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

private fun maskExecutionValue(html: String): String? {
    val forms = form.findAll(html).toList()
    if (forms.size != 1) return null
    val inputs = input.findAll(html).toList()
    val candidates = inputs.mapNotNull { item ->
        val raw = item.groupValues[1]
        val attrs = attributes(raw) ?: return null
        if (attrs["name"] != "execution") return@mapNotNull null
        if (item.range.first !in forms.single().range || attrs.keys.any {
                it !in setOf("name", "type", "value", "id", "class", "placeholder", "autocomplete")
            } || (attrs["type"]?.lowercase() ?: "text") !in setOf("hidden", "text")) return null
        val field = attribute.findAll(raw).singleOrNull { it.groupValues[1].equals("value", ignoreCase = true) }
            ?: return null
        // MatchResult ranges are common Kotlin APIs. Capture-group ranges are not.
        val rawStart = item.range.first + "<input".length
        val quoteOffset = field.value.indexOfAny(charArrayOf('"', '\''))
        val start = rawStart + field.range.first + quoteOffset + 1
        val end = rawStart + field.range.last
        start until end
    }
    if (candidates.size > 1) return null
    val value = candidates.singleOrNull() ?: return html
    return html.replaceRange(value, " ".repeat(value.count()))
}

private fun decodeAttribute(value: String): String? {
    val decoded = StringBuilder(value.length)
    var offset = 0
    while (offset < value.length) {
        if (value[offset] != '&') {
            decoded.append(value[offset++])
            continue
        }
        // Consume only the original reference; decoded characters must never be
        // scanned again as a new reference (HTML decodes attributes once).
        val entity = attributeEntities.firstOrNull { value.startsWith(it.first, offset) } ?: return null
        decoded.append(entity.second)
        offset += entity.first.length
    }
    return decoded.toString()
}

private val attributeEntities = listOf("&amp;" to '&', "&quot;" to '"', "&#39;" to '\'', "&lt;" to '<', "&gt;" to '>')

private val meta = Regex("<meta\\b([^>]*)>", RegexOption.IGNORE_CASE)
private val metaOpen = Regex("<meta\\b", RegexOption.IGNORE_CASE)
private val form = Regex("<form\\b([^>]*)>([\\s\\S]*?)</form\\s*>", RegexOption.IGNORE_CASE)
private val formOpen = Regex("<form\\b", RegexOption.IGNORE_CASE)
private val formClose = Regex("</form\\b", RegexOption.IGNORE_CASE)
private val input = Regex("<input\\b([^>]*)>", RegexOption.IGNORE_CASE)
private val inputOpen = Regex("<input\\b", RegexOption.IGNORE_CASE)
private val attribute = Regex("([A-Za-z_:][-A-Za-z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
private val unsupportedControl = Regex("<(?:button|select|textarea|option|output|fieldset)\\b", RegexOption.IGNORE_CASE)
private val associatedControl = Regex("<[^>]*\\s(?:form|formaction|formmethod|formenctype|formtarget|formnovalidate)\\s*(?:=|\\s|/?>)", RegexOption.IGNORE_CASE)
private val builtInHidden = Regex("<(?:dialog|details)\\b", RegexOption.IGNORE_CASE)
private val classAttribute = Regex("<[^>]*?\\sclass\\s*=\\s*(['\"])(.*?)\\1", RegexOption.IGNORE_CASE)
private val classAttributeStart = Regex("<[^>]*?\\sclass\\s*=", RegexOption.IGNORE_CASE)
private val hiddenClass = Regex("(?:hidden|hide|invisible|collapse|collapsed|sr-only|sr-only-focusable|visually-hidden|d-none|d-(?:sm|md|lg|xl|xxl)-none|error|errors|alert-danger|invalid-feedback)", RegexOption.IGNORE_CASE)
private val errorRole = Regex("<[^>]*\\srole\\s*=\\s*(?:['\"]\\s*alert\\s*['\"]|alert(?=\\s|/?>))", RegexOption.IGNORE_CASE)

private fun hasHiddenClass(html: String): Boolean {
    val attrs = classAttribute.findAll(html).toList()
    if (classAttributeStart.findAll(html).count() != attrs.size) return true
    return attrs.any { attr ->
        val value = attr.groupValues[2]
        '&' in value || value.split(Regex("\\s+")).any { hiddenClass.matches(it) }
    }
}
private val challenge = Regex("(?:身份认证|身份验证|认证|验证).{0,16}(?:拒绝|失败|未通过|不成功)|(?:拒绝|失败|未通过).{0,16}(?:身份认证|身份验证|认证|验证)|authentication.{0,16}(?:denied|failed|rejected)|(?:账号|账户|帐号).{0,16}(?:冻结|停用|禁用|锁定)|(?:冻结|停用|禁用|锁定).{0,16}(?:账号|账户|帐号)|account.{0,16}(?:frozen|disabled|locked)|扫码|二维码|qr.?login|qr.?code|\\bqr\\b|登录.{0,12}(?:拒绝|锁定|失败|限制)|(?:拒绝|锁定|限制).{0,12}登录|captcha|verifycode|verification|sms.?token|second.?factor|otp|\\bmfa\\b|two.?factor|multi.?factor|2fa|slider|slide.?verif|滑块|滑动验证|验证码|二次验证|双因子|双重认证|多因素|短信验证", RegexOption.IGNORE_CASE)

private val unsupportedRawTextOpen = Regex("<(?:xmp|plaintext|noembed|noframes|textarea|style)\\b", RegexOption.IGNORE_CASE)
private val titleOpen = Regex("<title\\b", RegexOption.IGNORE_CASE)
private val iframeOpen = Regex("<iframe\\b", RegexOption.IGNORE_CASE)
private val scriptOpen = Regex("<script\\b", RegexOption.IGNORE_CASE)
private val divOpen = Regex("<div\\b", RegexOption.IGNORE_CASE)
private val inertBlocks = listOf(
    Triple(Regex("<script\\b[^>]*>[\\s\\S]*?</script\\s*>", RegexOption.IGNORE_CASE), scriptOpen, Regex("</script\\b", RegexOption.IGNORE_CASE)),
    Triple(Regex("<template\\b[^>]*>[\\s\\S]*?</template\\s*>", RegexOption.IGNORE_CASE), Regex("<template\\b", RegexOption.IGNORE_CASE), Regex("</template\\b", RegexOption.IGNORE_CASE)),
    Triple(Regex("<noscript\\b[^>]*>[\\s\\S]*?</noscript\\s*>", RegexOption.IGNORE_CASE), Regex("<noscript\\b", RegexOption.IGNORE_CASE), Regex("</noscript\\b", RegexOption.IGNORE_CASE)),
)
private val activeEmbed = Regex("<(?:iframe|frame|frameset|object|embed|applet)\\b", RegexOption.IGNORE_CASE)
private val eventHandler = Regex("<[^>]*\\son[a-z]+\\s*=", RegexOption.IGNORE_CASE)
private val styleTag = Regex("<style\\b", RegexOption.IGNORE_CASE)
private val stylesheet = Regex("<link\\b([^>]*)>", RegexOption.IGNORE_CASE)
private val stylesheetOpen = Regex("<link\\b", RegexOption.IGNORE_CASE)
private val knownStylesheets = listOf("/cas/css/bootstrap.min.css", "/cas/css/index.css", "/cas/css/slideCaptcha.css", "/cas/css/verify.css")
private val baseTag = Regex("<base\\b", RegexOption.IGNORE_CASE)
// A hidden or disabled ancestor may change whether the visible form is usable.
private val hiddenStructure = Regex("<[^>]+(?:\\s(?:hidden|disabled|inert)(?:\\s|=|/?>)|\\sstyle\\s*=|aria-hidden\\s*=\\s*['\"]true['\"]|display\\s*:\\s*none|visibility\\s*:\\s*hidden)", RegexOption.IGNORE_CASE)

// Narrowly recognize an empty placeholder and an inert selector declaration only.
private val inactiveCaptchaPlaceholder = Regex("<div\\s+id\\s*=\\s*['\"]captchaParent['\"]\\s+style\\s*=\\s*['\"]\\s*display\\s*:\\s*none\\s*;?\\s*['\"]\\s*>\\s*</div\\s*>", RegexOption.IGNORE_CASE)
private val staticSelectorScript = Regex("<script\\s*>\\s*const\\s+selector\\s*=\\s*['\"]#captchaParent['\"]\\s*;?\\s*</script\\s*>", RegexOption.IGNORE_CASE)
