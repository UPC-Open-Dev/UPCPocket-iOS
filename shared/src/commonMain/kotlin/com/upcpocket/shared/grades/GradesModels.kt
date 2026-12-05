package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError

class GradesTerm(val year: String, val term: String)
class GradesIndex(val terms: List<GradesTerm>, val currentTerm: GradesTerm?)
enum class GradesTermState { LOADED, FAILED, NOT_REQUESTED }
enum class GradesBand { SCORE_90_100, SCORE_80_89, SCORE_70_79, SCORE_60_69, SCORE_BELOW_60 }
class GradesCourse(
    val term: GradesTerm,
    val ordinal: Int,
    val name: String,
    val scoreText: String?,
    val creditsText: String?,
    val nature: String?,
    val examType: String?,
    val band: GradesBand?,
    val pendingReason: String?,
)
class GradesTermResult(
    val term: GradesTerm,
    val state: GradesTermState,
    val rows: List<GradesCourse>,
    val error: PocketError?,
    val fetchedAtEpochMillis: Long?,
)
class GradesSelection(val rows: List<GradesCourse>, val summary: GradesSummary)
class GradesSummary(
    val includedCount: Int,
    val pendingCount: Int,
    val passedCount: Int,
    val earnedCredits: Double,
    val attemptedCredits: Double,
    val weightedAverage: Double?,
    val gpa: Double?,
    val requiredAverage: Double?,
    val requiredGpa: Double?,
    val passRate: Double?,
    val requiredPending: Boolean,
)
class GradesReport(val index: GradesIndex, val terms: List<GradesTermResult>) {
    fun select(year: String?, term: String?, nature: String?, band: GradesBand?, includedOnly: Boolean): GradesSelection {
        val all = terms.flatMap { it.rows }
        val duplicate = all.groupingBy { it.name.trim() }.eachCount().filterValues { it > 1 }.keys
        val rows = all.map { c ->
            val credit = c.creditsText?.toDoubleOrNull()
            val reason = when {
                c.name.trim() in duplicate -> "同名课程待核"
                c.pendingReason != null -> c.pendingReason
                score(c.scoreText) == null -> "成绩待核"
                credit == null || !credit.isFinite() || credit <= 0.0 -> "学分待核"
                else -> null
            }
            if (reason == c.pendingReason) c else GradesCourse(
                c.term, c.ordinal, c.name, c.scoreText, c.creditsText, c.nature, c.examType, c.band, reason,
            )
        }
            .filter { course ->
                val matchesTerm = year == null && term == null ||
                    course.term.year == year && course.term.term == term
                val matchesNature = nature == null ||
                    if (nature == "性质未知") course.nature.isNullOrBlank() else course.nature == nature
                matchesTerm && matchesNature && (band == null || course.band == band)
            }
        val included = rows.mapNotNull { course ->
            val points = score(course.scoreText)
            val credits = course.creditsText?.toDoubleOrNull()
            if (course.pendingReason != null || points == null || credits == null || !credits.isFinite() || credits <= 0.0) null
            else Triple(course, points, credits)
        }
        // Scale before multiplication so even extreme but finite credits cannot overflow the mean.
        fun average(items: List<Triple<GradesCourse, Double, Double>>, gpa: Boolean): Double? {
            val scale = items.maxOfOrNull { it.third } ?: return null
            val denominator = items.sumOf { it.third / scale }
            if (denominator <= 0.0 || !denominator.isFinite()) return null
            return items.sumOf {
                val metric = if (gpa) { if (it.second >= 60) it.second / 10 - 5 else 0.0 } else it.second
                (it.third / scale) * metric / denominator
            }.takeIf { it.isFinite() }
        }
        fun creditSum(items: List<Triple<GradesCourse, Double, Double>>): Double =
            items.fold(0.0) { total, item -> (total + item.third).coerceAtMost(Double.MAX_VALUE) }
        val passed = included.filter { it.second >= 60 }
        val required = included.filter { requiredNature(it.first.nature) == true }
        val includedCourses = included.map { it.first }
        val pending = rows.filter { it.pendingReason != null }
        val requiredPending = rows.any { requiredNature(it.nature) == null } ||
            pending.any { requiredNature(it.nature) != false }
        return GradesSelection(
            if (includedOnly) includedCourses else rows,
            GradesSummary(included.size, pending.size, passed.size, creditSum(passed), creditSum(included),
                average(included, false), average(included, true), average(required, false),
                average(required, true), if (included.isEmpty()) null else passed.size.toDouble() / included.size,
                requiredPending),
        )
    }
}
private fun requiredNature(nature: String?): Boolean? = when (nature) {
    "必修", "必修课", "必修课程" -> true
    "选修", "选修课", "选修课程", "限选", "限选课", "任选", "任选课",
    "公共选修", "公共选修课", "专业选修", "专业选修课", "通识选修" -> false
    else -> null
}
internal fun score(text: String?): Double? = when (text?.trim()) {
    "优秀" -> 95.0
    "良好" -> 85.0
    "中等" -> 75.0
    "及格" -> 65.0
    "不及格", "不通过" -> 40.0
    "通过" -> 80.0
    else -> text?.trim()?.toDoubleOrNull()?.takeIf { it.isFinite() && it in 0.0..100.0 }
}

internal fun band(score: Double?): GradesBand? = score?.let {
    when {
        it >= 90 -> GradesBand.SCORE_90_100
        it >= 80 -> GradesBand.SCORE_80_89
        it >= 70 -> GradesBand.SCORE_70_79
        it >= 60 -> GradesBand.SCORE_60_69
        else -> GradesBand.SCORE_BELOW_60
    }
}
