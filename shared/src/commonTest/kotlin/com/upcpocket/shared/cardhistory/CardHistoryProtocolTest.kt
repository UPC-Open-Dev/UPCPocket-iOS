// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CardHistoryProtocolTest {
    private val sample = """{"code":200,"data":{"total":2,"pages":1,"records":[
        {"orderId":"fixture-a","resume":"合成收入","tranamt":5000,"typeFrom":"1","jndatetimeStr":"2026-11-12 12:00:00"},
        {"orderId":"fixture-b","resume":"合成消费","tranamt":820,"typeFrom":"2","effectdateStr":"2026-11-12 11:00:00"}
    ]}}"""

    @Test fun identitiesMustBeCompleteAndUnanimous() {
        CardHistoryProtocol.requireIdentity("""{"code":200,"data":{"user":{"sno":"S99999999","studentNo":"S99999999"}}}""", "S99999999")
        for (body in listOf(
            """{"code":200,"data":{"sno":"S99999999","username":"S99999998"}}""",
            """{"code":200,"data":{"sno":"S99999999","studentId":"S*****999"}}""",
            """{"code":200,"data":{"id":"S99999999"}}""",
            """{"code":200,"data":{"sno":"S99999999","nested":[{"studentNo":"S99999998"}]}}""",
        )) assertFailsWith<PocketFailure> { CardHistoryProtocol.requireIdentity(body, "S99999999") }
        assertEquals(PocketError.INVALID_INPUT, assertFailsWith<PocketFailure> { CardHistoryProtocol.requireIdentity("{}", "S****") }.error)
        CardHistoryProtocol.requireIdentity("""{"code":200,"data":{"user":{"sno":"B26999999","studentNo":"B26999999"}}}""", "B26999999")
        for (invalid in listOf("b26999999", "B2699999")) {
            assertEquals(
                PocketError.INVALID_INPUT,
                assertFailsWith<PocketFailure> { CardHistoryProtocol.requireIdentity("{}", invalid) }.error,
            )
        }
    }

    @Test fun duplicateIdentityKeysAndEscapedAliasesAreRejected() {
        val cases = listOf(
            """{"code":200,"data":{"sno":"S00000001","sno":"S99999999"}}""",
            """{"code":200,"data":{"sno":"S00000001","s\u006eo":"S99999999"}}""",
            """{"code":200,"data":{"sno":"S00000001"},"data":{"sno":"S99999999"}}""",
            """{"code":200,"data":{"user":{"sno":"S00000001","sno":"S99999999"}}}""",
            """{"code":200,"data":{"users":[{"studentId":"S00000001","studentId":"S99999999"}]}}""",
        )
        cases.forEach { assertEquals(PocketError.PROTOCOL, assertFailsWith<PocketFailure> { CardHistoryProtocol.requireIdentity(it, "S99999999") }.error) }
        CardHistoryProtocol.requireIdentity("""{"code":200,"data":{"sno":"S99999999","info":{"sno":"S99999999"},"other":[{"x":1},{"x":2}]}}""", "S99999999")
    }

    @Test fun signedAmountsAndExplicitEmpty() {
        val page = CardHistoryProtocol.parseFirstPage(sample.replace("\"tranamt\":820", "\"tranamt\":820.00"))
        assertEquals(listOf(5000L, -820L), page.rows.map { it.amountFen })
        assertEquals(listOf("收入", "支出"), page.rows.map { it.category })
        assertEquals("合成消费", page.rows[1].title)
        assertFalse(page.hasMore)
        val empty = CardHistoryProtocol.parseFirstPage("""{"code":200,"data":{"total":0,"pages":0,"records":[]}}""")
        assertTrue(empty.rows.isEmpty())
    }

    @Test fun shortAndEmptyPagesFollowAndroidPaginationRules() {
        val short = CardHistoryProtocol.parseFirstPage(sample.replace("\"total\":2", "\"total\":120").replace("\"pages\":1", "\"pages\":4"))
        assertEquals(2, short.rows.size)
        assertEquals(120, short.total)
        assertTrue(short.hasMore)
        for ((total, pages) in listOf(0 to 0, 0 to 1, 10 to 0, 10 to 2)) {
            val empty = CardHistoryProtocol.parseFirstPage("""{"code":200,"data":{"total":$total,"pages":$pages,"records":[]}}""")
            assertTrue(empty.rows.isEmpty())
            assertEquals(total, empty.total)
            assertEquals(pages, empty.pages)
        }
    }

    @Test fun malformedAmountsDirectionsAndPaginationFailClosed() {
        for (body in listOf(
            sample.replace("\"tranamt\":820", "\"tranamt\":820.5"),
            sample.replace("\"tranamt\":820", "\"tranamt\":-820"),
            sample.replace("\"typeFrom\":\"2\"", "\"typeFrom\":\"3\""),
            sample.replace("fixture-b", "fixture-a"),
            sample.replace("\"pages\":1", "\"pages\":0"),
            sample.replace("\"total\":2", "\"total\":1"),
        )) assertFailsWith<PocketFailure> { CardHistoryProtocol.parseFirstPage(body) }
        assertEquals(PocketError.AUTH_REQUIRED, assertFailsWith<PocketFailure> { CardHistoryProtocol.parseFirstPage("""{"code":401,"data":{"records":[],"total":0,"pages":0}}""") }.error)
    }
}
