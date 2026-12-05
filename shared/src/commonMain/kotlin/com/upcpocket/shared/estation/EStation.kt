package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import io.ktor.client.HttpClient
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpHeaders
import io.ktor.http.URLParserException
import io.ktor.http.Url
import io.ktor.utils.io.readRemaining
import kotlinx.io.IOException
import kotlinx.io.readByteArray
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

private const val ORIGIN = "https://service.upc.edu.cn"
private const val MAX_BYTES = 2L * 1024 * 1024

enum class EStationAccess { NATIVE_FORM, EXTERNAL, MINI_PROGRAM, FORM_UNKNOWN, GUIDE_ONLY, UNKNOWN }
enum class EStationMaterialsState { MISSING, EMPTY, AVAILABLE }
class EStationItem internal constructor(
    val rowKey: Int,
    internal val id: Long,
    val name: String,
    val department: String?,
    val access: EStationAccess,
    val idAmbiguous: Boolean,
)
class EStationPage internal constructor(
    val items: List<EStationItem>,
    val total: Int,
    val page: Int,
    val pageSize: Int,
    val hasMore: Boolean,
    val pageInRange: Boolean,
)
class EStationMaterial internal constructor(val label: String, val value: String, val truncated: Boolean)
class EStationGuide internal constructor(
    val title: String,
    val department: String?,
    val summaryText: String,
    val summaryTruncated: Boolean,
    val handlingPlace: String?,
    val handlingTimes: String?,
    val chargeType: String?,
    val charge: String?,
    val formCount: Int?,
    val startNodes: List<String>,
    val access: EStationAccess,
    val externalHost: String?,
    val materialsState: EStationMaterialsState,
    val materials: List<EStationMaterial>,
    val materialsTruncated: Boolean,
    val selectionMayBeAmbiguous: Boolean,
)
class EStationCatalog internal constructor(internal val items: List<EStationItem>) {
    fun search(keyword: String, page: Int): PocketResult<EStationPage> = pocketResult {
        val trimmed = keyword.trim()
        if (page !in 1..50 || trimmed.codePointCount() > 40) fail(PocketError.INVALID_INPUT)
        val words = trimmed.split(Regex("[\\s\\u0085\\u00a0\\u1680\\u2000-\\u200a\\u2028\\u2029\\u202f\\u205f\\u3000]+"))
            .filter { it.isNotEmpty() }.map { it.uppercase().lowercase() }
        val found = items.filter { item ->
            val text = "${item.name} ${item.department.orEmpty()}".uppercase().lowercase()
            words.all { it in text }
        }
        val offset = (page - 1) * 20
        val inRange = page <= maxOf(1, (found.size + 19) / 20)
        val selected = if (inRange) found.drop(offset).take(20) else emptyList()
        EStationPage(selected, found.size, page, 20, offset + selected.size < found.size, inRange)
    }
}

internal class EStationHttp(private val client: HttpClient) {
    suspend fun get(id: Long? = null): JsonObject = try {
        val url = if (id == null) "$ORIGIN/api/apps/list" else "$ORIGIN/api/apps/detail?id=$id&userview=1"
        client.prepareRequest(url) {
            header(HttpHeaders.Accept, "application/json")
            header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
            header(HttpHeaders.AcceptEncoding, "identity")
            header(HttpHeaders.CacheControl, "no-store")
        }.execute { response ->
            val status = response.status.value
            if (status == 401 || status == 403 ||
                (status in 300..399 && isLoginRedirect(response.headers[HttpHeaders.Location]))
            ) fail(PocketError.AUTH_REQUIRED)
            if (status != 200) fail(PocketError.UPSTREAM)
            val mime = response.headers[HttpHeaders.ContentType]?.substringBefore(';')?.trim()?.lowercase()
            val mediaToken = "[a-z0-9!#$%&'*+.^_`|~-]+"
            if (mime == null || !mime.matches(Regex("$mediaToken/$mediaToken")) ||
                !mime.substringAfter('/').contains("json")
            ) fail(PocketError.PROTOCOL)
            val encoding = response.headers[HttpHeaders.ContentEncoding]
            if (encoding != null && !encoding.equals("identity", true)) fail(PocketError.PROTOCOL)
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
            val bytes = response.bodyAsChannel().readRemaining(MAX_BYTES + 1).use { it.readByteArray() }
            if (bytes.size > MAX_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
            val text = try { bytes.decodeToString(throwOnInvalidSequence = true) } catch (_: CharacterCodingException) { fail(PocketError.PROTOCOL) }
            try { Json.parseToJsonElement(text) as? JsonObject ?: fail(PocketError.PROTOCOL) } catch (_: SerializationException) { fail(PocketError.PROTOCOL) }
        }
    } catch (_: HttpRequestTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: ConnectTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: SocketTimeoutException) { fail(PocketError.TIMEOUT) }
    catch (_: IOException) { fail(PocketError.NETWORK) }
}
private fun parseExternalUrl(raw: String): Url? = try {
    Url(raw)
} catch (_: URLParserException) {
    null
} catch (_: IllegalArgumentException) {
    null
}

private fun isLoginRedirect(location: String?): Boolean {
    if (location == null) return false
    if (location == "/site/login/cas-login" || location.startsWith("/site/login/cas-login?")) return true
    if (!location.startsWith("https://", true)) return false
    val url = parseExternalUrl(location) ?: return false
    if (url.user != null || url.password != null || url.port != 443) return false
    return (url.host.equals("service.upc.edu.cn", true) && url.encodedPath == "/site/login/cas-login") ||
        (url.host.equals("cas.upc.edu.cn", true) && url.encodedPath == "/cas/login")
}

class EStationRepository internal constructor(private val http: EStationHttp) {
    val officialPortalUrl: String get() = "$ORIGIN/"
    suspend fun loadCatalog(): PocketResult<EStationCatalog> = pocketResult { parseCatalog(http.get()) }
    suspend fun loadGuide(catalog: EStationCatalog, rowKey: Int): PocketResult<EStationGuide> = pocketResult {
        val item = catalog.items.firstOrNull { it.rowKey == rowKey } ?: fail(PocketError.INVALID_INPUT)
        parseGuide(http.get(item.id), item)
    }
}
private fun JsonElement?.objectValue(): JsonObject = this as? JsonObject ?: fail(PocketError.PROTOCOL)
private fun JsonObject.text(key: String): String? = when (val v = this[key]) {
    null, JsonNull -> null
    is JsonPrimitive -> if (v.isString) v.content else fail(PocketError.PROTOCOL)
    else -> fail(PocketError.PROTOCOL)
}
private fun JsonElement?.integer(): Long? {
    val p = this as? JsonPrimitive ?: return null
    return p.content.takeIf { it.matches(Regex("-?(?:0|[1-9][0-9]*)")) }?.toLongOrNull()
}
private fun JsonObject.intNumber(key: String): Int? {
    val v = this[key] as? JsonPrimitive ?: return null
    if (v.isString) return null
    return v.integer()?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()
}
private fun envelope(document: JsonObject): JsonObject {
    when (document["e"].integer() ?: fail(PocketError.PROTOCOL)) {
        0L -> Unit
        10042L, 100421L, 30000L -> fail(PocketError.AUTH_REQUIRED)
        else -> fail(PocketError.UPSTREAM)
    }
    return document["d"].objectValue()
}
private fun optionalArray(obj: JsonObject, key: String): JsonArray? = when (val v = obj[key]) {
    null, JsonNull -> null
    is JsonArray -> v
    else -> fail(PocketError.PROTOCOL)
}
private fun host(raw: String?): String? {
    if (raw.isNullOrBlank() || raw.length > 4096) return null
    val input = raw.trim()
    if (!input.startsWith("https://", true) && !input.startsWith("http://", true)) return null
    if (input.any { it <= ' ' || it == '\\' || it == '\u007f' }) return null
    val authority = input.substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#')
    if (authority.isEmpty() || '@' in authority) return null
    val url = parseExternalUrl(input) ?: return null
    return url.host.takeIf { url.protocol.name in listOf("http", "https") && it.isNotBlank() && url.user == null && url.password == null }
}
private fun access(obj: JsonObject, form: Boolean): EStationAccess {
    val type = obj.intNumber("type")
    val jump = obj.intNumber("jump_type")
    val url = obj.text("url_pc")?.takeIf { it.isNotBlank() } ?: obj.text("url")
    return when {
        type == 4 && jump == 2 -> EStationAccess.MINI_PROGRAM
        type == 4 && jump == 1 && host(url) != null -> EStationAccess.EXTERNAL
        type in listOf(1, 2) && form -> EStationAccess.NATIVE_FORM
        type == 1 -> EStationAccess.NATIVE_FORM
        type == 2 -> EStationAccess.FORM_UNKNOWN
        type == null -> EStationAccess.UNKNOWN
        else -> EStationAccess.GUIDE_ONLY
    }
}
private fun parseCatalog(document: JsonObject): EStationCatalog {
    val rows = envelope(document)["list"] as? JsonArray ?: fail(PocketError.PROTOCOL)
    data class Row(val key: Int, val id: Long, val name: String, val department: String?, val folder: Boolean, val access: EStationAccess)
    val parsed = rows.mapIndexed { index, element ->
        val obj = element.objectValue()
        val id = obj["id"].integer()?.takeIf { it > 0 } ?: fail(PocketError.PROTOCOL)
        val name = obj.text("name")?.let { safeText(it, 200).value }?.takeIf { it.isNotEmpty() }
            ?: fail(PocketError.PROTOCOL)
        val folderValue = obj["is_folder"]
        val folder = when (folderValue) {
            null, JsonNull -> false
            is JsonPrimitive -> if (folderValue.isString) fail(PocketError.PROTOCOL) else folderValue.booleanOrNull ?: (folderValue.integer()?.let { it != 0L } ?: fail(PocketError.PROTOCOL))
            else -> fail(PocketError.PROTOCOL)
        }
        Row(index, id, name, obj.text("departName")?.let { safeText(it, 200).value }?.takeIf { it.isNotEmpty() }, folder, access(obj, false))
    }
    val counts = parsed.groupingBy { it.id }.eachCount()
    return EStationCatalog(parsed.filterNot { it.folder }.map { EStationItem(it.key, it.id, it.name, it.department, it.access, counts.getValue(it.id) > 1) })
}

private fun String.codePointCount(): Int = length - indices.count { this[it].isLowSurrogate() && it > 0 && this[it - 1].isHighSurrogate() }
private fun String.takePoints(limit: Int): String {
    var i = 0
    var count = 0
    while (i < length && count < limit) {
        i += if (this[i].isHighSurrogate() && i + 1 < length && this[i + 1].isLowSurrogate()) 2 else 1
        count++
    }
    return substring(0, i)
}
internal data class SafeText(val value: String, val truncated: Boolean)
internal fun safeText(raw: String, limit: Int): SafeText {
    // Bound the source before tokenization; an unfinished tag discards its remainder.
    val source = raw.take(16384)
    val buffer = StringBuilder()
    var position = 0
    var skippedTag: String? = null
    var skipDepth = 0
    while (position < source.length) {
        if (source[position] != '<') {
            if (skippedTag == null) buffer.append(source[position])
            position++
            continue
        }
        if (source.startsWith("<!--", position)) {
            val end = source.indexOf("-->", position + 4)
            if (end < 0) break
            position = end + 3
            continue
        }
        val end = source.indexOf('>', position + 1)
        if (end < 0) break
        val tagText = source.substring(position + 1, end).trim()
        val closing = tagText.startsWith('/')
        val tag = tagText.removePrefix("/").trimStart().takeWhile { it.isLetterOrDigit() }.lowercase()
        if (skippedTag != null) {
            if (tag == skippedTag && closing) {
                skipDepth--
                if (skipDepth == 0) skippedTag = null
            } else if (tag == skippedTag && !tagText.endsWith('/')) skipDepth++
        } else if (!closing && tag in setOf("script", "style", "noscript", "iframe", "svg")) {
            if (!tagText.endsWith('/')) { skippedTag = tag; skipDepth = 1 }
        } else if (tag in setOf("p", "div", "br", "li", "tr", "table", "h1", "h2", "h3", "h4", "h5", "h6")) {
            buffer.append('\n')
        }
        position = end + 1
    }
    var text = buffer.toString()
    text = text.replace(Regex("&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos|nbsp);")) { match ->
        val entity = match.groupValues[1]
        when (entity) {
            "amp" -> "&"; "lt" -> "<"; "gt" -> ">"; "quot" -> "\""; "apos" -> "'"; "nbsp" -> " "
            else -> {
                val point = if (entity.startsWith("#x", true)) entity.drop(2).toIntOrNull(16) else entity.drop(1).toIntOrNull()
                when {
                    point == null || point !in 1..0x10ffff || point in 0xd800..0xdfff -> ""
                    point < 0x10000 -> point.toChar().toString()
                    else -> { val n = point - 0x10000; "${(0xd800 + (n shr 10)).toChar()}${(0xdc00 + (n and 1023)).toChar()}" }
                }
            }
        }
    }
    text = text.replace(Regex("(?i)\\b(?:https?|ftp|file|content)(?:://|%3a%2f%2f)[^\\s<>\"']+"), "[链接已隐藏]")
        .replace(Regex("(?i)\\b(?:[a-z0-9-]+\\.)+[a-z]{2,}(?::[0-9]+)?(?:/[^\\s<>\"']*|\\?[^\\s<>\"']*)?"), "[链接已隐藏]")
        .replace(Regex("(?i)/(?:[a-z0-9._~%-]+/)*(?:attachments?|files?|download|upload)(?:/[^\\s<>\"'?#]*)?(?:[?#][^\\s<>\"']*)?"), "[附件链接已隐藏]")
        .replace(Regex("(?i)\\b(ticket|token|access[_-]?token|refresh[_-]?token|authorization|auth|session(?:id)?|jsessionid|file[_-]?id|attachment[_-]?id|inst(?:ance)?[_-]?id)(?:\\s*[:=]\\s*|%3d)[^\\s&;,<>\"']+"), "$1=[信息已隐藏]")
        .replace(Regex("(?i)([\"']?(?:ticket|token|access[_-]?token|refresh[_-]?token|authorization|auth|session(?:id)?|jsessionid|file[_-]?id|attachment[_-]?id|inst(?:ance)?[_-]?id)[\"']?\\s*[:=]\\s*[\"']?)[^\\s&;,<>\"']+"), "$1[信息已隐藏]")
        .replace(Regex("(?<![A-Za-z0-9_])ST-[!-~]{5,}"), "[票据已隐藏]")
        .replace(Regex("[ \\t\\r]+"), " ").replace(Regex(" *\\n *"), "\n").replace(Regex("\\n{3,}"), "\n\n").trim()
    return SafeText(text.takePoints(limit), raw.length > source.length || text.codePointCount() > limit)
}
private fun field(obj: JsonObject, key: String, limit: Int): String? = obj.text(key)?.let { safeText(it, limit).value }.takeUnless { it.isNullOrBlank() }
private fun parseGuide(document: JsonObject, item: EStationItem): EStationGuide {
    val data = envelope(document)
    if (data["id"].integer() != item.id) fail(PocketError.PROTOCOL)
    val title = field(data, "name", 200) ?: fail(PocketError.PROTOCOL)
    val summary = safeText(data.text("explain").orEmpty(), 8000)
    val rawMaterials = optionalArray(data, "detailed_information")
    val materials = mutableListOf<EStationMaterial>()
    var truncated = false
    rawMaterials?.forEach { element ->
        val row = element.objectValue()
        val field = row.text("field").orEmpty()
        if (field == "person" || field == "person_tel") return@forEach
        val label = safeText(row.text("label") ?: field, 120).value
        val value = safeText(row.text("value").orEmpty(), 1000)
        if (label.isNotEmpty() || value.value.isNotEmpty()) {
            if (materials.size >= 40) truncated = true else materials.add(EStationMaterial(label, value.value, value.truncated))
            truncated = truncated || value.truncated
        }
    }
    val state = when { rawMaterials == null -> EStationMaterialsState.MISSING; materials.isEmpty() -> EStationMaterialsState.EMPTY; else -> EStationMaterialsState.AVAILABLE }
    val forms = optionalArray(data, "forms")
    val nodes = optionalArray(data, "start_node").orEmpty().mapNotNull { field(it.objectValue(), "node_name", 80) }.take(5)
    val rawUrl = data.text("url_pc")?.takeIf { it.isNotBlank() } ?: data.text("url")
    return EStationGuide(title, item.department?.let { safeText(it, 200).value }, summary.value, summary.truncated,
        field(data, "handle_place", 200), field(data, "handling_times", 200), field(data, "is_charge", 80), field(data, "charge", 120),
        forms?.size, nodes, access(data, !forms.isNullOrEmpty()), host(rawUrl), state, materials.toList(), truncated,
        item.idAmbiguous || !title.equals(item.name, ignoreCase = true))
}
