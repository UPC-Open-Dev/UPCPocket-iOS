package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import io.ktor.client.HttpClient
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.Parameters
import io.ktor.http.parameters
import io.ktor.utils.io.readRemaining
import kotlinx.io.IOException
import kotlinx.io.readByteArray

internal class TangdaowanPowerClient(private val client: HttpClient) {
    suspend fun fetchBuildings(): List<String> =
        ElectricityProtocol.parseForm(fetchPage()).buildings

    suspend fun query(building: String, room: String): ElectricityQueryResult {
        val form = ElectricityProtocol.parseForm(fetchPage())
        if (form.buildings.none { it == building }) {
            fail(PocketError.INVALID_INPUT)
        }
        val html = postForm(form, building, room)
        return ElectricityProtocol.parseResult(html, room)
    }

    private suspend fun fetchPage(): String = transport {
        client.prepareRequest(ElectricityProtocol.FORM_PAGE_URL) {
            method = HttpMethod.Get
            header(HttpHeaders.Accept, "text/html,application/xhtml+xml")
            header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
            header(HttpHeaders.CacheControl, "no-store")
        }.execute { response ->
            val status = response.status.value
            if (status in 300..399) fail(PocketError.AUTH_REQUIRED)
            if (status !in 200..299) fail(PocketError.UPSTREAM)
            response.readLimitedUtf8()
        }
    }

    private suspend fun postForm(form: ElectricityForm, building: String, room: String): String = transport {
        val body = parameters {
            append("__VIEWSTATE", form.viewState)
            append("__VIEWSTATEGENERATOR", form.viewStateGenerator)
            append("__EVENTVALIDATION", form.eventValidation)
            append("lou", building)
            append("yonghu", room)
            append("chaxun", "查询")
        }
        client.prepareRequest(ElectricityProtocol.PAGE_URL) {
            method = HttpMethod.Post
            header(HttpHeaders.Accept, "text/html,application/xhtml+xml")
            header(HttpHeaders.AcceptLanguage, "zh-CN,zh;q=0.9")
            header(HttpHeaders.CacheControl, "no-store")
            setBody(FormDataContent(body))
        }.execute { response ->
            val status = response.status.value
            if (status in 300..399) fail(PocketError.UPSTREAM)
            if (status !in 200..299) fail(PocketError.UPSTREAM)
            response.readLimitedUtf8()
        }
    }

    private suspend fun HttpResponse.readLimitedUtf8(): String {
        if ((headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_RESPONSE_BYTES) {
            fail(PocketError.RESPONSE_TOO_LARGE)
        }
        val bytes = bodyAsChannel().readRemaining(MAX_RESPONSE_BYTES + 1).use { it.readByteArray() }
        if (bytes.size > MAX_RESPONSE_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
        return try {
            bytes.decodeToString(throwOnInvalidSequence = true)
        } catch (_: CharacterCodingException) {
            fail(PocketError.PROTOCOL)
        }
    }

    private suspend fun <T> transport(block: suspend () -> T): T = try {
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

    private companion object {
        const val MAX_RESPONSE_BYTES = 1024L * 1024L
    }
}
