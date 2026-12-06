package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.StudentIdFormat
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.utils.io.readRemaining
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.readByteArray
import kotlin.time.Clock

internal class CardBalanceClient(private val client: HttpClient) {
    suspend fun fetch(studentId: String): String = transport {
        val form = CardBalanceProtocol.form(studentId)
        client.prepareRequest(CardBalanceProtocol.ENDPOINT) {
            method = HttpMethod.Post
            header(HttpHeaders.Accept, "*/*")
            header("X-Requested-With", "XMLHttpRequest")
            header(HttpHeaders.UserAgent, "UPC-Pocket/1.2")
            header(HttpHeaders.CacheControl, "no-cache, no-store")
            setBody(FormDataContent(form))
        }.execute { response ->
            val status = response.status.value
            if (status !in 200..299) fail(PocketError.UPSTREAM)
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_RESPONSE_BYTES) {
                fail(PocketError.RESPONSE_TOO_LARGE)
            }
            val bytes = response.bodyAsChannel().readRemaining(MAX_RESPONSE_BYTES + 1).use { it.readByteArray() }
            if (bytes.size > MAX_RESPONSE_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
            try {
                bytes.decodeToString(throwOnInvalidSequence = true)
            } catch (_: CharacterCodingException) {
                fail(PocketError.PROTOCOL)
            }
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
        const val MAX_RESPONSE_BYTES = 256L * 1024L
    }
}

class CardBalanceRepository internal constructor(
    private val store: CardBalanceStore,
    private val client: CardBalanceClient,
    private val clock: Clock,
) {
    private val stateLock = Mutex()
    private val requestLock = Mutex()
    private var generation = 0

    fun isValidStudentId(value: String): Boolean = StudentIdFormat.isValid(value)

    suspend fun cached(accountVersion: String, studentId: String): PocketResult<CardBalanceState> = pocketResult {
        if (accountVersion.isBlank() || !StudentIdFormat.isValid(studentId)) fail(PocketError.INVALID_INPUT)
        stateLock.withLock { store.read(accountVersion, studentId) }
    }

    suspend fun refresh(
        accountVersion: String,
        studentId: String,
        authorization: TimetableAuthorization,
    ): PocketResult<CardBalanceState> = pocketResult {
        if (accountVersion.isBlank() || !StudentIdFormat.isValid(studentId)) fail(PocketError.INVALID_INPUT)
        requestLock.withLock {
            val startGeneration = stateLock.withLock {
                authorization.run {}
                generation
            }
            val body = authorizedRequest(authorization, startGeneration) {
                client.fetch(studentId)
            }
            val snapshot = CardBalanceProtocol.parse(
                body = body,
                accountVersion = accountVersion,
                expectedStudentId = studentId,
                fetchedAtEpochMillis = clock.now().toEpochMilliseconds(),
            )
            stateLock.withLock {
                if (generation != startGeneration) fail(PocketError.SUPERSEDED)
                withContext(NonCancellable) {
                    store.save(snapshot) { commitAction ->
                        if (generation != startGeneration) fail(PocketError.SUPERSEDED)
                        authorization.run(commitAction)
                    }
                }
            }
        }
    }

    suspend fun clear(): PocketResult<Boolean> = stateLock.withLock {
        pocketResult {
            withContext(NonCancellable) {
                generation++
                store.clear()
                true
            }
        }
    }

    private suspend fun <T> authorizedRequest(
        authorization: TimetableAuthorization,
        startGeneration: Int,
        action: suspend () -> T,
    ): T = coroutineScope {
        val request = async(start = CoroutineStart.LAZY) { action() }
        try {
            stateLock.withLock {
                if (generation != startGeneration) fail(PocketError.SUPERSEDED)
                authorization.run {
                    authorization.bind(request)
                    request.start()
                }
            }
            request.await()
        } catch (cancelled: CancellationException) {
            currentCoroutineContext().ensureActive()
            stateLock.withLock {
                if (generation != startGeneration) fail(PocketError.SUPERSEDED)
                authorization.run {}
            }
            throw cancelled
        } catch (failure: PocketFailure) {
            stateLock.withLock {
                if (generation != startGeneration) fail(PocketError.SUPERSEDED)
                authorization.run {}
            }
            throw failure
        } finally {
            request.cancel()
        }
    }
}
