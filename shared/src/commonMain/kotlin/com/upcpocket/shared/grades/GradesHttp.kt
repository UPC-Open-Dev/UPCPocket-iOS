package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.APP_HOST
import com.upcpocket.shared.network.APP_ORIGIN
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
import io.ktor.utils.io.readRemaining
import kotlinx.io.readByteArray
import kotlinx.io.IOException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

internal class GradesHttp(private val client: HttpClient) {
    suspend fun request(endpoint: GradesEndpoint, cookies: List<GradesWebCookie>, now: Long, form: Parameters? = null): JsonObject = try {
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
            if (response.status.value in listOf(401,403)) fail(PocketError.AUTH_REQUIRED)
            if (response.status.value != 200) fail(PocketError.UPSTREAM)
            if (endpoint == GradesEndpoint.INDEX && response.headers[HttpHeaders.ContentType]?.substringBefore(';')?.trim()?.lowercase() != "application/json") bad()
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > 4L*1024*1024) fail(PocketError.RESPONSE_TOO_LARGE)
            val bytes = response.bodyAsChannel().readRemaining(4L*1024*1024+1).use { it.readByteArray() }
            if (bytes.size > 4*1024*1024) fail(PocketError.RESPONSE_TOO_LARGE)
            val text = try { bytes.decodeToString(throwOnInvalidSequence = true) } catch (_: CharacterCodingException) { bad() }
            try { Json.parseToJsonElement(text) as? JsonObject ?: bad() } catch (_: kotlinx.serialization.SerializationException) { bad() }
        }
    } catch (_: HttpRequestTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: ConnectTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: SocketTimeoutException) { fail(PocketError.TIMEOUT) } catch (_: IOException) { fail(PocketError.NETWORK) }
}
internal fun matches(request: String, path: String) = path.startsWith('/') && (request == path || request.startsWith(if (path.endsWith('/')) path else "$path/"))
internal fun validCookie(c: GradesWebCookie, now: Long): Boolean = c.domain.removePrefix(".").equals(APP_HOST,true) && c.expiresAtEpochMillis > now && (matches(INDEX,c.path) || matches(DATA,c.path)) && Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}").matches(c.name) && Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{1,4096}").matches(c.value)
