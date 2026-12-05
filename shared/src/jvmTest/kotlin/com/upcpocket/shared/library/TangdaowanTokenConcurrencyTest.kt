package com.upcpocket.shared.library

import com.upcpocket.shared.timetable.TimetableAuthorization
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class TangdaowanTokenConcurrencyTest {
    @Test fun losingClaimCannotCancelWinnerAfterGateRelease() {
        for (loserMode in listOf("allowed", "rejected", "throws")) {
            val mutex = Any()
            val winnerConsumed = CountDownLatch(1)
            val loserReturned = CountDownLatch(1)
            val gate = TimetableAuthorization { action ->
                synchronized(mutex) { action() }
                when (Thread.currentThread().name) {
                    "token-winner" -> {
                        winnerConsumed.countDown()
                        check(loserReturned.await(5, TimeUnit.SECONDS))
                    }
                    "token-loser" -> if (loserMode == "throws") error("synthetic gate failure")
                }
                Thread.currentThread().name != "token-loser" || loserMode != "rejected"
            }
            val login = TangdaowanLogin().also { it.bindAuthorization(gate) }
            val token = TangdaowanAppToken("fixture-token", login, gate)
            val winnerPool = Executors.newSingleThreadExecutor { Thread(it, "token-winner") }
            val loserPool = Executors.newSingleThreadExecutor { Thread(it, "token-loser") }
            try {
                val winner = winnerPool.submit<String?> { token.takeIfCurrent() }
                assertTrue(winnerConsumed.await(5, TimeUnit.SECONDS), loserMode)
                val loser = loserPool.submit<String?> {
                    try { token.takeIfCurrent() } finally { loserReturned.countDown() }
                }
                assertEquals(null, loser.get(5, TimeUnit.SECONDS), loserMode)
                assertEquals("fixture-token", winner.get(5, TimeUnit.SECONDS), loserMode)
                assertEquals(null, token.takeIfCurrent(), loserMode)
            } finally {
                loserReturned.countDown()
                winnerPool.shutdownNow()
                loserPool.shutdownNow()
            }
        }
    }
}
