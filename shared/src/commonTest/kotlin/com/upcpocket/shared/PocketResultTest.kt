package com.upcpocket.shared

import kotlinx.coroutines.CancellationException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull

class PocketResultTest {
    @Test
    fun mapsPocketFailureToExactError() {
        val result = pocketResult<String> { fail(PocketError.AUTH_REQUIRED) }
        assertNull(result.value)
        assertEquals(PocketError.AUTH_REQUIRED, result.error)
    }

    @Test
    fun convertsUnexpectedRuntimeExceptionsToProtocolError() {
        val stateResult = pocketResult<String> { throw IllegalStateException("bad state") }
        assertNull(stateResult.value)
        assertEquals(PocketError.PROTOCOL, stateResult.error)

        val argResult = pocketResult<String> { throw IllegalArgumentException("bad header") }
        assertNull(argResult.value)
        assertEquals(PocketError.PROTOCOL, argResult.error)
    }

    @Test
    fun rethrowsCancellationException() {
        assertFailsWith<CancellationException> {
            pocketResult<String> { throw CancellationException("cancelled") }
        }
    }
}
