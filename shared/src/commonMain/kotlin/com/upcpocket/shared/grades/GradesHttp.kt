package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.APP_HOST
import com.upcpocket.shared.network.APP_ORIGIN
import com.upcpocket.shared.network.CAS_HOST
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.resolveTimetableAuthUrl
import io.ktor.client.HttpClient
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.request.setBody
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.statement.bodyAsChannel
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.Parameters
import io.ktor.http.Url
import io.ktor.http.parseServerSetCookieHeader
import io.ktor.utils.io.readRemaining
import kotlinx.io.readByteArray
import kotlinx.io.IOException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

internal class GradesResponse(val document: JsonObject, val setCookies: List<String>)
internal class GradesHttp(internal val client: HttpClient) {
    suspend fun request(endpoint: GradesEndpoint, cookies: List<GradesWebCookie>, now: Long, form: Parameters? = null): GradesResponse = try {
        val path = endpoint.path
        val header = cookies.filter { it.expiresAtEpochMillis > now && matches(path,it.path) }.sortedByDescending { it.path.length }.joinToString("; ") { "${it.name}=${it.value}" }
        if (header.isEmpty() || header.length > 16384) fail(PocketError.AUTH_REQUIRED)
        client.prepareRequest("$APP_ORIGIN$path") {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept,"application/json, text/plain, */*")
            header(HttpHeaders.CacheControl,"no-store")
            header(HttpHeaders.Referrer,"$APP_ORIGIN$PAGE")
            header("X-Requested-With","XMLHttpRequest")
            header(HttpHeaders.Cookie,header)
            if (form != null) setBody(FormDataContent(form))
        }.execute { response ->
            val status = response.status.value
            val destination = if (status in 300..399) response.headers.getAll(HttpHeaders.Location)?.singleOrNull()
                ?.let { resolveTimetableAuthUrl(Url("$APP_ORIGIN$path"), it) } else null
            val bareCasLogin = destination != null && destination.host.equals(CAS_HOST, ignoreCase = true) &&
                destination.encodedPath == "/cas/login" && destination.parameters.isEmpty() && destination.fragment.isEmpty()
            if (status in listOf(401,403) || bareCasLogin || (destination != null &&
                    (CasService.GRADES.isLogin(destination) || CasService.GRADES.isInteractive(destination) || CasService.GRADES.isCallback(destination)))) {
                fail(PocketError.AUTH_REQUIRED)
            }
            if (status != 200) fail(PocketError.UPSTREAM)
            if (endpoint == GradesEndpoint.INDEX && response.headers[HttpHeaders.ContentType]?.substringBefore(';')?.trim()?.lowercase() != "application/json") bad()
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > 4L*1024*1024) fail(PocketError.RESPONSE_TOO_LARGE)
            val bytes = response.bodyAsChannel().readRemaining(4L*1024*1024+1).use { it.readByteArray() }
            if (bytes.size > 4*1024*1024) fail(PocketError.RESPONSE_TOO_LARGE)
            val text = try { bytes.decodeToString(throwOnInvalidSequence = true) } catch (_: CharacterCodingException) { bad() }
            val document = try { Json.parseToJsonElement(text) as? JsonObject ?: bad() } catch (_: kotlinx.serialization.SerializationException) { bad() }
            GradesResponse(document, response.headers.getAll(HttpHeaders.SetCookie).orEmpty())
        }
    } catch (_: HttpRequestTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: ConnectTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: SocketTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: IOException) { fail(PocketError.NETWORK) }
}
internal fun matches(request: String, path: String) = path.startsWith('/') && (request == path || request.startsWith(if (path.endsWith('/')) path else "$path/"))
internal fun validCookie(c: GradesWebCookie, now: Long): Boolean = c.domain.removePrefix(".").equals(APP_HOST,true) && c.expiresAtEpochMillis > now && (matches(INDEX,c.path) || matches(DATA,c.path)) && Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}").matches(c.name) && Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{1,4096}").matches(c.value)

internal fun updateGradeCookies(old: List<GradesWebCookie>, headers: List<String>, requestPath: String, now: Long): List<GradesWebCookie> {
    val updated = old.filter { validCookie(it, now) }.associateByTo(linkedMapOf()) { it.name to it.path }
    for (header in headers) {
        if (header.length > 8192) continue
        val parsed = runCatching { parseServerSetCookieHeader(header) }.getOrNull() ?: continue
        val path = parsed.path?.takeIf { it.startsWith('/') } ?: requestPath.substringBeforeLast('/').ifEmpty { "/" }
        val expiry = parsed.maxAge?.let { now + it.toLong() * 1000 } ?: parsed.expires?.timestamp ?: Long.MAX_VALUE
        val cookie = GradesWebCookie(parsed.name, parsed.value, parsed.domain ?: APP_HOST, path, expiry)
        val key = cookie.name to cookie.path
        if (expiry <= now) {
            val probe = GradesWebCookie(cookie.name, cookie.value.ifEmpty { "x" }, cookie.domain, cookie.path, Long.MAX_VALUE)
            if (validCookie(probe, now)) updated.remove(key)
        } else if (validCookie(cookie, now)) updated[key] = cookie
    }
    return updated.values.toList()
}
