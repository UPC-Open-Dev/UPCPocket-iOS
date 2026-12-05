package com.upcpocket.shared.network

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsChannel
import io.ktor.client.statement.HttpResponse
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.Parameters
import io.ktor.http.Url
import io.ktor.utils.io.readRemaining
import kotlinx.io.IOException
import kotlinx.io.readByteArray
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

internal fun HttpClientConfig<*>.configureSchoolHttp() {
    followRedirects = false
    expectSuccess = false
    install(HttpTimeout) {
        requestTimeoutMillis = 20_000
    }
}

internal expect fun platformHttpClient(): HttpClient

internal class SchoolHttp(private val client: HttpClient) {
    suspend fun request(
        endpoint: SchoolEndpoint,
        form: Parameters? = null,
        cookieHeader: String? = null,
    ): SchoolResponse = schoolTransport {
        client.prepareRequest("$APP_ORIGIN${endpoint.path}") {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, if (endpoint.requiresSession) "application/json, text/plain, */*" else "application/json")
            header(HttpHeaders.CacheControl, "no-store")
            if (endpoint.requiresSession) {
                header("X-Requested-With", "XMLHttpRequest")
                header(HttpHeaders.Referrer, "$APP_ORIGIN$TIMETABLE_PAGE")
                header(HttpHeaders.Cookie, cookieHeader ?: fail(PocketError.AUTH_REQUIRED))
            }
            if (form != null) setBody(FormDataContent(form))
        }.execute { response ->
            val status = response.status.value
            val redirect = response.headers[HttpHeaders.Location]
            val loginRedirect = status in 300..399 && redirect != null &&
                (parseLoginUrl(redirect)?.isTimetableLoginNavigation() == true ||
                    redirect == TIMETABLE_CALLBACK || redirect.startsWith("$TIMETABLE_CALLBACK?"))
            if (endpoint.requiresSession && (status == 401 || status == 403 || loginRedirect)) {
                fail(PocketError.AUTH_REQUIRED)
            }
            if (status != 200) fail(PocketError.UPSTREAM)
            val body = response.readDocument()
            if (endpoint.requiresSession && looksLikeLogin(body)) fail(PocketError.AUTH_REQUIRED)
            SchoolResponse(parseObject(body), response.headers.getAll(HttpHeaders.SetCookie).orEmpty())
        }
    }

    /** A single verified CAS or timetable callback request. Redirects are processed by the caller. */
    suspend fun requestTimetableLogin(
        url: Url,
        cookie: String?,
        form: Parameters? = null,
        formPage: Url? = null,
    ): TimetableLoginResponse = schoolTransport {
        val casLogin = url.isTimetableCasLogin()
        if ((!casLogin && !url.isTimetableCallbackDestination()) ||
            (form != null && (!casLogin || formPage?.isTimetableCasLogin() != true))
        ) fail(PocketError.PROTOCOL)

        client.prepareRequest(url) {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, "text/html, application/xhtml+xml")
            header(HttpHeaders.CacheControl, "no-store")
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
            if (form != null) {
                header(HttpHeaders.Origin, "https://$CAS_HOST")
                header(HttpHeaders.Referrer, formPage.toString())
                setBody(FormDataContent(form))
            }
        }.execute { response ->
            val status = response.status.value
            val body = if (casLogin && form == null && status == 200) response.readDocument() else ""
            TimetableLoginResponse(
                status,
                response.headers.getAll(HttpHeaders.Location)?.singleOrNull(),
                response.headers.getAll(HttpHeaders.SetCookie).orEmpty(),
                body,
            )
        }
    }

    /** Credential requests and callbacks are independently constrained to the fixed service. */
    suspend fun requestSavedCas(service: CasService, url: Url, cookie: String?, form: Parameters? = null, formPage: Url? = null): TimetableLoginResponse = schoolTransport {
        val cas = service.isLogin(url)
        if ((!cas && !service.isCallback(url) && !service.isLanding(url)) ||
            (form != null && (!cas || formPage == null || !service.isLogin(formPage)))) fail(PocketError.PROTOCOL)
        client.prepareRequest(url) {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, "text/html, application/xhtml+xml")
            header(HttpHeaders.CacheControl, "no-store")
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
            if (form != null) {
                header(HttpHeaders.Origin, "https://$CAS_HOST")
                header(HttpHeaders.Referrer, formPage.toString())
                setBody(FormDataContent(form))
            }
        }.execute { response ->
            val status = response.status.value
            val body = if (cas && form == null && status == 200) response.readDocument() else ""
            TimetableLoginResponse(status, response.headers.getAll(HttpHeaders.Location)?.singleOrNull(), response.headers.getAll(HttpHeaders.SetCookie).orEmpty(), body)
        }
    }

    /** A fixed Tangdaowan bootstrap or validated same-origin handoff GET. */
    suspend fun requestTangdaowanHop(url: Url, cookie: String?): TimetableLoginResponse = schoolTransport {
        val service = CasService.TANGDAOWAN
        val entry = parseLoginUrl("https://libspace.upc.edu.cn/remote/static/sso/login?redirectUrl=https%3A%2F%2Flibspace.upc.edu.cn%2Flibseat%2F%23%2Flogin")
        val seat = parseLoginUrl(url.toString()) != null && url.host.equals(service.host, true) &&
            (url.encodedPath == "/libseat" || url.encodedPath.startsWith("/libseat/")) && url.parameters.isEmpty()
        if (url.fragment.isNotEmpty() || (url != entry && !service.isCallback(url) && !seat)) fail(PocketError.PROTOCOL)
        client.prepareRequest(url) {
            method = HttpMethod.Get
            header(HttpHeaders.Accept, "text/html, application/xhtml+xml")
            header(HttpHeaders.CacheControl, "no-store")
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
        }.execute { response ->
            TimetableLoginResponse(response.status.value, response.headers.getAll(HttpHeaders.Location)?.singleOrNull(),
                response.headers.getAll(HttpHeaders.SetCookie).orEmpty(), "")
        }
    }

    /** Anonymous, non-redirecting read of one prevalidated CAS asset. */
    suspend fun requestTimetableAsset(path: String): String = schoolTransport {
        if (!com.upcpocket.shared.timetable.isTimetableAssetPath(path)) fail(PocketError.AUTH_REQUIRED)
        client.prepareRequest("https://$CAS_HOST$path") {
            method = HttpMethod.Get
            header(HttpHeaders.Accept, "*/*")
            header(HttpHeaders.CacheControl, "no-store")
        }.execute { response ->
            if (response.status.value != 200 ||
                (response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_ASSET_BYTES
            ) fail(PocketError.AUTH_REQUIRED)
            val bytes = response.bodyAsChannel().readRemaining(MAX_ASSET_BYTES + 1).use { it.readByteArray() }
            if (bytes.size > MAX_ASSET_BYTES) fail(PocketError.AUTH_REQUIRED)
            try { bytes.decodeToString(throwOnInvalidSequence = true) }
            catch (_: CharacterCodingException) { fail(PocketError.AUTH_REQUIRED) }
        }
    }

    private suspend fun <T> schoolTransport(block: suspend () -> T): T = try {
        block()
    } catch (_: HttpRequestTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: ConnectTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: SocketTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: IOException) {
        fail(PocketError.NETWORK)
    }

    private suspend fun HttpResponse.readDocument(): String {
        if ((headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_RESPONSE_BYTES) {
            fail(PocketError.RESPONSE_TOO_LARGE)
        }
        val bytes = bodyAsChannel().readRemaining(MAX_RESPONSE_BYTES + 1).use { it.readByteArray() }
        if (bytes.size > MAX_RESPONSE_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
        return decode(bytes)
    }

    private fun decode(bytes: ByteArray): String = try {
        bytes.decodeToString(throwOnInvalidSequence = true).trimStart('\uFEFF', '\u200B').trim()
    } catch (_: CharacterCodingException) {
        protocolError()
    }

    private fun parseObject(body: String): JsonObject = try {
        Json.parseToJsonElement(body) as? JsonObject ?: protocolError()
    } catch (_: SerializationException) {
        protocolError()
    }

    private fun looksLikeLogin(body: String): Boolean {
        if (!body.startsWith('<')) return false
        val prefix = body.take(8192)
        return prefix.contains("$CAS_HOST/cas/login", ignoreCase = true) || passwordField.containsMatchIn(prefix)
    }

    private companion object {
        const val MAX_RESPONSE_BYTES = 2L * 1024 * 1024
        const val MAX_ASSET_BYTES = 512L * 1024
        val passwordField = Regex("<input\\b[^>]*type\\s*=\\s*['\"]password['\"]", RegexOption.IGNORE_CASE)
    }
}

internal class SchoolResponse(val document: JsonObject, val setCookies: List<String>)

internal class TimetableLoginResponse(
    val status: Int,
    val location: String?,
    val setCookies: List<String>,
    val body: String,
)

internal val casFormStatuses = setOf(200, 401, 403)
