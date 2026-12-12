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
class GradesBandTotals(val band: GradesBand, val includedCount: Int, val attemptedCredits: Double)
class GradesOverview(val summary: GradesSummary, val bands: List<GradesBandTotals>)

class GradesReport(val index: GradesIndex, val terms: List<GradesTermResult>) {
    private class Normalized(
        val course: GradesCourse,
        val points: Double?,
        val credits: Double?,
        val required: Boolean?,
    ) {
        val included: Boolean get() = course.pendingReason == null && points != null && credits != null
    }

    private val normalized: List<Normalized> by lazy {
        val all = terms.flatMap { it.rows }
        val duplicates = all.groupingBy { it.name.trim() }.eachCount().filterValues { it > 1 }.keys
        all.map { course ->
            val points = score(course.scoreText)
            val credits = course.creditsText?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0.0 }
            val reason = when {
                course.name.trim() in duplicates -> "同名课程待核"
                course.pendingReason != null -> course.pendingReason
                points == null -> "成绩待核"
                credits == null -> "学分待核"
                else -> null
            }
            val row = if (reason == course.pendingReason) course else GradesCourse(
                course.term, course.ordinal, course.name, course.scoreText, course.creditsText,
                course.nature, course.examType, course.band, reason,
            )
            Normalized(row, points, credits, requiredNature(course.nature))
        }
    }

    fun select(year: String?, term: String?, nature: String?, band: GradesBand?, includedOnly: Boolean): GradesSelection {
        val rows = normalized.filter { row ->
            val course = row.course
            val matchesNature = nature == null ||
                if (nature == "性质未知") course.nature.isNullOrBlank() else course.nature == nature
            matchesTerm(course, year, term) && matchesNature && (band == null || course.band == band)
        }
        val included = rows.filter { it.included }
        return GradesSelection((if (includedOnly) included else rows).map { it.course }, summary(rows, included))
    }

    fun overview(year: String?, term: String?): GradesOverview {
        val rows = normalized.filter { matchesTerm(it.course, year, term) }
        val included = rows.filter { it.included }
        val groupedBands = included.groupBy { it.course.band }
        val bands = GradesBand.entries.map { band ->
            val entries = groupedBands[band].orEmpty()
            GradesBandTotals(band, entries.size, creditSum(entries))
        }
        return GradesOverview(summary(rows, included), bands)
    }

    private fun matchesTerm(course: GradesCourse, year: String?, term: String?): Boolean =
        year == null && term == null || course.term.year == year && course.term.term == term

    private fun summary(rows: List<Normalized>, included: List<Normalized>): GradesSummary {
        val passed = included.filter { it.points!! >= 60 }
        val required = included.filter { it.required == true }
        val pending = rows.filter { it.course.pendingReason != null }
        val requiredPending = rows.any { it.required == null } || pending.any { it.required != false }
        return GradesSummary(
            included.size, pending.size, passed.size, creditSum(passed), creditSum(included),
            average(included, false), average(included, true), average(required, false),
            average(required, true), if (included.isEmpty()) null else passed.size.toDouble() / included.size,
            requiredPending,
        )
    }

    // Scale before multiplication so even extreme but finite credits cannot overflow the mean.
    private fun average(items: List<Normalized>, gpa: Boolean): Double? {
        val scale = items.maxOfOrNull { it.credits!! } ?: return null
        val denominator = items.sumOf { it.credits!! / scale }
        if (denominator <= 0.0 || !denominator.isFinite()) return null
        return items.sumOf {
            val points = it.points!!
            val metric = if (gpa) { if (points >= 60) points / 10 - 5 else 0.0 } else points
            (it.credits!! / scale) * metric / denominator
        }.takeIf { it.isFinite() }
    }

    private fun creditSum(items: List<Normalized>): Double =
        items.fold(0.0) { total, item -> (total + item.credits!!).coerceAtMost(Double.MAX_VALUE) }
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
