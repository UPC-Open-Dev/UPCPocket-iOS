package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.UpcPocket
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class TimetableNativeBackgroundTest {
    @Test fun onlineSyncFailsClosedOnBackgroundWorker() = runBlocking {
        withContext(Dispatchers.Default) {
            val result = UpcPocket.timetable.syncWeek("2026-2027", "1", 1)
            assertEquals(PocketError.CLOSED_SOURCE, result.error)
            assertNull(result.value)
        }
    }
}
