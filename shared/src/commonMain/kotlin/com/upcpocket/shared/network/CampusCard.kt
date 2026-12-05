package com.upcpocket.shared.network

import io.ktor.http.Url
import io.ktor.http.URLProtocol

internal const val CARD_HOST = "mb-xyk.upc.edu.cn"
internal const val CARD_ORIGIN = "https://$CARD_HOST"
internal const val CARD_CALLBACK = "/berserker-auth/cas/login/wislearn"
internal const val CARD_TARGET = "$CARD_ORIGIN/plat/?name=loginTransit"
internal const val CARD_ENTRY = "$CARD_ORIGIN/berserker-auth/cas/redirect/wislearn?targetUrl=https%3A%2F%2Fmb-xyk.upc.edu.cn%2Fplat%2F%3Fname%3DloginTransit"
internal const val CARD_SERVICE = "http://$CARD_HOST$CARD_CALLBACK?targetUrl=https%3A%2F%2Fmb-xyk.upc.edu.cn%2Fplat%2F%3Fname%3DloginTransit"

// Reject ambiguity before Ktor's bounded query parser can discard any input.
internal fun cardRawQuerySafe(raw: String): Boolean {
    val question = raw.indexOf('?')
    if (question < 0) return true
    val query = raw.substring(question + 1).substringBefore('#')
    if (query.isEmpty()) return false
    val parts = query.split('&')
    if (parts.size > 64 || parts.any { it.isEmpty() || it.substringBefore('=').isEmpty() }) return false
    var i = 0
    while (i < query.length) {
        if (query[i] == '%') {
            if (i + 2 >= query.length || query.substring(i + 1, i + 3).any { it !in '0'..'9' && it !in 'a'..'f' && it !in 'A'..'F' }) return false
            i += 3
        } else i++
    }
    return true
}
internal fun cardCasEntry(raw: String): Url? {
    if (!cardRawQuerySafe(raw)) return null
    val url = parseLoginUrl(raw) ?: return null
    return url.takeIf(::cardLogin)
}
internal fun cardLogin(url: Url): Boolean {
    if (parseLoginUrl(url.toString()) == null || url.host != CAS_HOST || url.encodedPath != "/cas/login" || url.fragment.isNotEmpty() ||
        url.parameters.names() != setOf("service") || url.parameters.getAll("service")?.size != 1) return false
    val raw = url.parameters["service"] ?: return false
    if (!raw.startsWith("http://$CARD_HOST$CARD_CALLBACK?") || !cardRawQuerySafe(raw)) return false
    val inner = runCatching { Url(raw) }.getOrNull() ?: return false
    return inner.protocol == URLProtocol.HTTP && inner.host == CARD_HOST && inner.port == 80 && inner.user == null && inner.password == null &&
        inner.encodedPath == CARD_CALLBACK && inner.fragment.isEmpty() && inner.parameters.names() == setOf("targetUrl") &&
        inner.parameters.getAll("targetUrl") == listOf(CARD_TARGET)
}

internal fun cardUrl(raw: String): Url? {
    if ('#' in raw || !cardRawQuerySafe(raw) || !raw.startsWith("https://", true) || raw.length > 32768 || raw.any { it <= ' ' || it == '\\' || it == '\u007f' }) return null
    val url = runCatching { Url(raw) }.getOrNull() ?: return null
    if (url.protocol != URLProtocol.HTTPS || url.host != CARD_HOST || url.port != 443 || url.user != null || url.password != null || url.fragment.isNotEmpty() ||
        '%' in url.encodedPath || "//" in url.encodedPath || url.encodedPath.split('/').any { it == "." || it == ".." }) return null
    // Ktor must not silently alter any raw path or query in an accepted target.
    val rawSuffix = raw.substringAfter("://").substringAfter('/', "")
    val emittedSuffix = url.toString().substringAfter("://").substringAfter('/', "")
    if (rawSuffix != emittedSuffix) return null
    return url
}
internal data class CardResult(val direct: String?, val ticket: String?)
internal fun cardResult(url: Url, web: Boolean = false): CardResult? {
    if (cardUrl(url.toString()) == null) return null
    val path = url.encodedPath
    if (if (web) path != "/plat" && path != "/plat/" && !path.startsWith("/campus-card/") else path != "/plat" && !path.startsWith("/plat/") && !path.startsWith("/campus-card/")) return null
    val p = url.parameters
    if (p.names().any { p.getAll(it)?.size != 1 } || p["visitor"] == "1") return null
    val direct = p["synjones-auth"]?.let { if (it.startsWith("bearer ", true)) it.substring(7) else it }
    val ticket = p["ticket"]
    if ((direct == null) == (ticket == null)) return null
    val value = direct ?: ticket ?: return null
    if (value.isBlank() || value.length > 16384 || value.any { it <= ' ' || it == '\u007f' }) return null
    return CardResult(direct, ticket)
}
internal fun cardCallback(url: Url): Boolean {
    if (cardUrl(url.toString()) == null || url.encodedPath != CARD_CALLBACK) return false
    val p = url.parameters
    val ticket = p["ticket"] ?: return false
    return p.names().all { it in setOf("ticket", "targetUrl") && p.getAll(it)?.size == 1 } &&
        ticket.startsWith("ST-") && ticket.length in 8..4096 && ticket.all { it in '!'..'~' } &&
        (p["targetUrl"] == null || p["targetUrl"] == CARD_TARGET)
}
internal fun cardHop(base: Url, raw: String): Url? {
    if (raw.length > 32768 || raw.any { it <= ' ' || it == '\\' || it == '\u007f' } || '#' in raw || raw.startsWith("//")) return null
    val absolute = when {
        raw.startsWith("https://", true) -> raw
        raw.startsWith("http://", true) -> {
            val prefix = "http://$CARD_HOST"
            if (!raw.startsWith(prefix, true)) return null
            val rest = raw.substring(prefix.length).let { if (it.startsWith(":80/")) it.substring(3) else it }
            if (!rest.startsWith("$CARD_CALLBACK?")) return null
            CARD_ORIGIN + rest
        }
        raw.startsWith('/') && base.host == CARD_HOST -> CARD_ORIGIN + raw
        raw.startsWith('?') && base.host == CARD_HOST -> CARD_ORIGIN + base.encodedPath + raw
        else -> return null
    }
    val url = cardUrl(absolute) ?: return null
    return url.takeIf { cardCallback(it) || cardResult(it) != null }
}
private val cardAssignment = Regex("""(?:window\s*\.\s*)?location\s*\.\s*href\s*=\s*(['"])([^'"\\\r\n]+)\1\s*;?""")
private val cardCall = Regex("""(?:window\s*\.\s*)?location\s*\.\s*(?:replace|assign)\s*\(\s*(['"])([^'"\\\r\n]+)\1\s*\)\s*;?""")
internal fun cardPageRedirect(body: String): String? =
    campusLiteralScript(body, cardAssignment) ?: campusLiteralScript(body, cardCall)
