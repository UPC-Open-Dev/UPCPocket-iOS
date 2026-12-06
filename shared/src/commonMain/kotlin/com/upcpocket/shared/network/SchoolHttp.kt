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
import io.ktor.http.ContentType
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
internal expect fun decodeJwxtLegacyHtml(bytes: ByteArray, charset: String): String?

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
            if (service == CasService.CHAOXING) {
                header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
                header(HttpHeaders.UserAgent, CHAOXING_MOBILE_USER_AGENT)
            }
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

    /** A fixed Chaoxing seat SSO hop GET; redirects are never automatically followed. */
    suspend fun requestChaoxingHop(url: Url, cookie: String?): TimetableLoginResponse = schoolTransport {
        if (!com.upcpocket.shared.library.isAllowedChaoxingHopUrl(url)) fail(PocketError.PROTOCOL)
        client.prepareRequest(url) {
            method = HttpMethod.Get
            header(HttpHeaders.Accept, "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
            header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
            header(HttpHeaders.UserAgent, CHAOXING_MOBILE_USER_AGENT)
            header(HttpHeaders.CacheControl, "no-store")
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
        }.execute { response ->
            val status = response.status.value
            val body = if (status == 200) response.readDocument() else ""
            TimetableLoginResponse(
                status,
                response.headers.getAll(HttpHeaders.Location)?.singleOrNull(),
                response.headers.getAll(HttpHeaders.SetCookie).orEmpty(),
                body,
            )
        }
    }

    /** Fixed campus bootstrap, handoff and read-only operations; redirects are never followed. */
    suspend fun requestCampusBootstrap(): TimetableLoginResponse = campusRequest(
        parseLoginUrl("https://jwxt.upc.edu.cn/sso.jsp") ?: fail(PocketError.PROTOCOL), null, null)

    suspend fun requestCampusHop(service: CasService, url: Url, cookie: String?): TimetableLoginResponse {
        if (campusHop(service, url, url.toString(), false) != url) fail(PocketError.PROTOCOL)
        return campusRequest(url, cookie, null)
    }

    suspend fun requestCampusRead(service: CasService, path: String, parameters: Parameters, form: Parameters?, cookie: String?): TimetableLoginResponse {
        if (!campusReadAllowed(service, path, parameters, form)) fail(PocketError.PROTOCOL)
        val builder = io.ktor.http.URLBuilder("https://${service.host}$path")
        builder.parameters.appendAll(parameters)
        return campusRequest(builder.build(), cookie ?: fail(PocketError.AUTH_REQUIRED), form, service == CasService.JWXT)
    }

    private suspend fun campusRequest(
        url: Url, cookie: String?, form: Parameters?, jwxtRead: Boolean = false,
    ): TimetableLoginResponse = schoolTransport {
        client.prepareRequest(url) {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, "text/html, application/xhtml+xml")
            header(HttpHeaders.CacheControl, "no-store")
            if (jwxtRead) {
                header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
                header(HttpHeaders.Referrer, "https://jwxt.upc.edu.cn/jsxsd/framework/xsMainV.htmlx")
                if (form != null) header(HttpHeaders.Origin, "https://jwxt.upc.edu.cn")
            }
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
            if (form != null) setBody(FormDataContent(form))
        }.execute { response ->
            val hsts = response.headers.getAll("Strict-Transport-Security")?.singleOrNull()?.let { value ->
                val ages = value.split(';').map { it.trim() }.filter { it.substringBefore('=').trim().equals("max-age", true) }
                ages.size == 1 && ages.single().matches(Regex("(?i)max-age\\s*=\\s*[0-9]+")) &&
                    (ages.single().substringAfter('=').trim().toLongOrNull() ?: 0) > 0
            } ?: false
            TimetableLoginResponse(response.status.value, response.headers.getAll(HttpHeaders.Location)?.singleOrNull(),
                response.headers.getAll(HttpHeaders.SetCookie).orEmpty(), response.readDocument(allowJwxtLegacyCharset = jwxtRead), hsts)
        }
    }

    suspend fun requestCardBootstrap(cookie: String? = null): TimetableLoginResponse =
        cardRequest(parseLoginUrl(CARD_ENTRY) ?: fail(PocketError.PROTOCOL), cookie, null, null)

    suspend fun requestCardHop(url: Url, cookie: String?): TimetableLoginResponse {
        if (!cardCallback(url)) fail(PocketError.PROTOCOL)
        return cardRequest(url, cookie, null, null)
    }

    suspend fun requestCardExchange(ticket: String, cookie: String?): TimetableLoginResponse {
        if (ticket.isBlank() || ticket.length > 16384 || ticket.any { it <= ' ' || it == '\u007f' }) fail(PocketError.PROTOCOL)
        val form = io.ktor.http.parameters {
            append("username", ticket); append("password", ticket); append("grant_type", "password"); append("scope", "all")
            append("loginFrom", "h5"); append("logintype", "sso"); append("device_token", "h5"); append("synAccessSource", "h5")
        }
        return cardRequest(parseLoginUrl("$CARD_ORIGIN/berserker-auth/oauth/token") ?: fail(PocketError.PROTOCOL), cookie, form, null)
    }

    suspend fun requestCardRead(identity: Boolean, token: String): TimetableLoginResponse {
        if (token.isBlank() || token.length > 16384 || token.any { it <= ' ' || it == '\u007f' }) fail(PocketError.PROTOCOL)
        val path = if (identity) "/berserker-base/user?synAccessSource=h5" else "/berserker-search/search/personal/turnover?size=50&current=1&synAccessSource=h5"
        return cardRequest(parseLoginUrl(CARD_ORIGIN + path) ?: fail(PocketError.PROTOCOL), null, null, token)
    }

    private suspend fun cardRequest(url: Url, cookie: String?, form: Parameters?, token: String?): TimetableLoginResponse = schoolTransport {
        client.prepareRequest(url) {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, "text/html, application/json")
            header(HttpHeaders.CacheControl, "no-store")
            if (cookie != null) header(HttpHeaders.Cookie, cookie)
            if (form != null) {
                // Public Synjones H5 OAuth client id/secret ("mobile_service_platform") retained only for compatibility-only CardHistoryRepository.
                header(HttpHeaders.Authorization, "Basic bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm06bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm1fc2VjcmV0")
                header("synAccessSource", "h5")
                header(HttpHeaders.Origin, CARD_ORIGIN)
                header(HttpHeaders.Referrer, "$CARD_ORIGIN/plat/")
                setBody(FormDataContent(form))
            }
            if (token != null) { header("synjones-auth", "bearer $token"); header("synAccessSource", "h5") }
        }.execute { response ->
            TimetableLoginResponse(response.status.value, response.headers.getAll(HttpHeaders.Location)?.singleOrNull(),
                response.headers.getAll(HttpHeaders.SetCookie).orEmpty(), response.readDocument())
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

    private suspend fun HttpResponse.readDocument(allowJwxtLegacyCharset: Boolean = false): String {
        if ((headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_RESPONSE_BYTES) {
            fail(PocketError.RESPONSE_TOO_LARGE)
        }
        val bytes = bodyAsChannel().readRemaining(MAX_RESPONSE_BYTES + 1).use { it.readByteArray() }
        if (bytes.size > MAX_RESPONSE_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
        // Some academic-system query forms declare a legacy Chinese charset.
        val charset = if (allowJwxtLegacyCharset) {
            headers[HttpHeaders.ContentType]?.let { value ->
                runCatching { ContentType.parse(value).parameter("charset") }.getOrNull()?.uppercase()
            }
        } else null
        if (charset == "GBK" || charset == "GB2312" || charset == "GB18030") {
            return decodeJwxtLegacyHtml(bytes, charset)?.trimStart('\uFEFF', '\u200B')?.trim() ?: protocolError()
        }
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
        const val CHAOXING_MOBILE_USER_AGENT =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        val passwordField = Regex("<input\\b[^>]*type\\s*=\\s*['\"]password['\"]", RegexOption.IGNORE_CASE)
    }
}

internal class SchoolResponse(val document: JsonObject, val setCookies: List<String>)

internal class TimetableLoginResponse(
    val status: Int,
    val location: String?,
    val setCookies: List<String>,
    val body: String,
    val hsts: Boolean = false,
)

internal val casFormStatuses = setOf(200, 401, 403)
