package com.upcpocket.shared.grades

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class GradesOverviewTest {
    @Test
    fun batchMatchesSelectionsWithDuplicatesPendingAndExtremeCredits() {
        val first = GradesTerm("2025-2026", "1")
        val second = GradesTerm("2025-2026", "2")
        fun course(term: GradesTerm, index: Int, name: String, value: String, credits: String, nature: String?) =
            GradesCourse(term, index, name, value, credits, nature, null, band(score(value)), null)

        val report = GradesReport(
            GradesIndex(listOf(first, second), second),
            listOf(
                GradesTermResult(first, GradesTermState.LOADED, listOf(
                    course(first, 0, "数学", "93", "1e308", "必修"),
                    course(first, 1, "物理", "85", "2", "选修"),
                    course(first, 2, "复修", "60", "2", "必修"),
                ), null, null),
                GradesTermResult(second, GradesTermState.LOADED, listOf(
                    course(second, 0, " 复修 ", "58", "2", null),
                    course(second, 1, "工程", "50", "2", null),
                    course(second, 2, "待核", "—", "1", "必修"),
                ), null, null),
            ),
        )

        for ((year, term) in listOf(null to null, first.year to first.term, second.year to second.term)) {
            val overview = report.overview(year, term)
            val selection = report.select(year, term, null, null, false)
            assertEquals(selection.summary.weightedAverage, overview.summary.weightedAverage)
            assertEquals(selection.summary.gpa, overview.summary.gpa)
            assertEquals(selection.summary.pendingCount, overview.summary.pendingCount)
            for (bucket in overview.bands) {
                val expected = report.select(year, term, null, bucket.band, true).summary
                assertEquals(expected.includedCount, bucket.includedCount)
                assertEquals(expected.attemptedCredits, bucket.attemptedCredits)
            }
        }
        assertTrue(report.overview(null, null).summary.weightedAverage!!.isFinite())
        assertTrue(report.select(null, first.term, null, null, false).rows.isEmpty())
    }
}
