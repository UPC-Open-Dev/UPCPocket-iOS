package com.upcpocket.shared

import kotlinx.coroutines.CancellationException

enum class PocketError {
    INVALID_INPUT,
    AUTH_REQUIRED,
    LOGIN_IN_PROGRESS,
    SUPERSEDED,
    CACHE_MISSING,
    NETWORK,
    TIMEOUT,
    UPSTREAM,
    PROTOCOL,
    RESPONSE_TOO_LARGE,
    STORAGE,
    CLOSED_SOURCE,
}

class PocketResult<T : Any> internal constructor(val value: T?, val error: PocketError?)

internal class PocketFailure(val error: PocketError) : Exception(error.name)

internal fun fail(error: PocketError): Nothing = throw PocketFailure(error)

internal inline fun <T : Any> pocketResult(block: () -> T): PocketResult<T> = try {
    PocketResult(block(), null)
} catch (failure: PocketFailure) {
    PocketResult(null, failure.error)
} catch (cancelled: CancellationException) {
    throw cancelled
} catch (_: Exception) {
    PocketResult(null, PocketError.PROTOCOL)
}

internal fun <T : Any> closedSourceResult(): PocketResult<T> = PocketResult(null, PocketError.CLOSED_SOURCE)
