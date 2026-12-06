// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail

/** Pure parsing of the individual profile, exam query and read-only exam tables. */
object JwxtExamProtocol {
    private const val MAX_HTML = 2 * 1024 * 1024

    fun parseIdentity(html: String): JwxtIdentityResult {
        if (JwxtHtmlLite.isCasLoginStub(html)) return JwxtIdentityResult(JwxtExamStatus.AUTH_REQUIRED, null)
        if (html.length > MAX_HTML) return JwxtIdentityResult(JwxtExamStatus.PROTOCOL_ERROR, null)
        val table = JwxtHtmlLite.findTableById(html, "xjkpTable")
            ?: return JwxtIdentityResult(JwxtExamStatus.PROTOCOL_ERROR, null)
        val ids = mutableListOf<String>()
        for (row in table.rows) {
            var index = 0
            while (index < row.cells.size) {
                val text = inline(row.cells[index].text)
                val colon = text.indexOfAny(charArrayOf('：', ':'))
                if (colon > 0 && text.substring(0, colon).filterNot(Char::isWhitespace) == "学号") {
                    ids += text.substring(colon + 1).trim(); index++; continue
                }
                if (text.trimEnd('：', ':').filterNot(Char::isWhitespace) == "学号") {
                    ids += row.cells.getOrNull(index + 1)?.text?.let(::inline).orEmpty(); index += 2; continue
                }
                index++
            }
        }
        val id = ids.singleOrNull()?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,128}")) }
            ?: return JwxtIdentityResult(JwxtExamStatus.IDENTITY_MISSING, null)
        return JwxtIdentityResult(JwxtExamStatus.SUCCESS, id)
    }

    fun parseOptions(html: String): JwxtExamOptionsResult {
        fun failure(status: JwxtExamStatus) = JwxtExamOptionsResult(status, emptyList(), emptyList())
        if (JwxtHtmlLite.isCasLoginStub(html)) return failure(JwxtExamStatus.AUTH_REQUIRED)
        if (html.length > MAX_HTML) return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val terms = JwxtHtmlLite.extractSelectOptions(html, "xnxqid")
        val categories = JwxtHtmlLite.extractSelectOptions(html, "xqlb")
        if (terms.isEmpty() && categories.isEmpty()) return failure(JwxtExamStatus.PROTOCOL_ERROR)
        return JwxtExamOptionsResult(JwxtExamStatus.SUCCESS, terms, categories)
    }

    internal fun parseDeferredOptions(html: String): JwxtExamOptionsResult {
        val error = pageError(html)
        if (error != null) return JwxtExamOptionsResult(error, emptyList(), emptyList())
        val terms = JwxtHtmlLite.extractSelectOptions(html, "xnxqid")
        val status = if (terms.isEmpty()) JwxtExamStatus.PROTOCOL_ERROR else JwxtExamStatus.SUCCESS
        return JwxtExamOptionsResult(status, terms, emptyList())
    }

    fun parseArrangements(html: String): JwxtExamResult {
        val table = parseTable(html, setOf("课程名称"), setOf("考试时间")) {
            JwxtExamArrangement(
                cell("校区", fallback = 1), cell("考试校区", fallback = 2), cell("场次", fallback = 3),
                cell("课程编号", fallback = 4), cell("课程名称", fallback = 5), cell("授课教师", "教师", fallback = 6),
                cell("考试时间", fallback = 7), cell("考场", fallback = 8), cell("座位号", fallback = 9),
                cell("准考证号", fallback = 10), cell("备注", fallback = 11),
            ).takeIf { it.courseName.isNotBlank() }
        }
        return JwxtExamResult(table.status, table.items)
    }

    internal fun parseInClassExams(html: String): JwxtExamTable<JwxtInClassExam> =
        parseTable(html, setOf("课程名称"), setOf("考试周次"), setOf("考试时间")) {
            JwxtInClassExam(
                cell("学年学期"), cell("课程编号"), cell("课程名称"),
                cell("考试周次"), cell("星期"), cell("节次"),
                cell("监考/主考", "监考", "主考"), cell("教室"),
                cell("考试时间"), cell("类型"), cell("备注"),
            ).takeIf { it.courseName.isNotBlank() }
        }

    internal fun parseLevelExams(html: String): JwxtExamTable<JwxtLevelExam> =
        parseTable(html, setOf("考级课程（等级）", "考级课程(等级)", "考级课程"), setOf("分数类成绩", "等级类成绩", "总成绩")) {
            JwxtLevelExam(
                cell("考级课程（等级）", "考级课程(等级)", "考级课程"),
                cell("分数类成绩"), cell("等级类成绩"),
                cell("开始时间"), cell("结束时间"), cell("审核状态"),
                cell("笔试", "笔试成绩"), cell("机试", "机试成绩"),
                cell("总成绩"), cell("非百分制成绩"),
            ).takeIf { it.examCourse.isNotBlank() }
        }

    internal fun parseDeferredExams(html: String): JwxtExamTable<JwxtDeferredExam> =
        parseTable(html, setOf("课程", "课程名称"), setOf("缓考原因"), setOf("审核状态")) {
            JwxtDeferredExam(
                cell("学期", "学年学期"), cell("课程", "课程名称"),
                cell("学时", "总学时"), cell("学分"),
                cell("考试方式", "考核方式"), cell("成绩标识"),
                cell("缓考原因"), cell("审核状态"), cell("申请时间"),
            ).takeIf { it.courseName.isNotBlank() }
        }

    internal fun parseMakeupStatus(html: String): JwxtMakeupStatus {
        when (pageError(html)) {
            JwxtExamStatus.AUTH_REQUIRED -> fail(PocketError.AUTH_REQUIRED)
            null -> Unit
            else -> fail(PocketError.PROTOCOL)
        }
        val body = JwxtHtmlLite.inlineText(html)
        return when {
            "不在报名时间" in body || "未在报名时间" in body -> JwxtMakeupStatus.OUTSIDE_REGISTRATION_PERIOD
            "补考报名" in body -> JwxtMakeupStatus.REGISTRATION_PAGE_AVAILABLE
            else -> fail(PocketError.PROTOCOL)
        }
    }

    private fun <T : Any> parseTable(
        html: String,
        vararg requiredHeaders: Set<String>,
        mapRow: Fields.() -> T?,
    ): JwxtExamTable<T> {
        fun failure(status: JwxtExamStatus) = JwxtExamTable<T>(status, emptyList())
        pageError(html)?.let { return failure(it) }
        val table = JwxtHtmlLite.findTableById(html, "dataList")
            ?: JwxtHtmlLite.findAllTables(html).firstOrNull { it.className?.contains("layui-table", true) == true }
            ?: return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val header = table.rows.firstOrNull() ?: return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val names = header.cells.map { normalizeHeader(it.text) }
        if (requiredHeaders.any { aliases -> aliases.none { normalizeHeader(it) in names } }) {
            return failure(JwxtExamStatus.PROTOCOL_ERROR)
        }
        val rows = table.rows.drop(1).filterNot { it.isHeaderRow }
        if (rows.isEmpty() || (rows.size == 1 && rows.single().cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) })) {
            return failure(JwxtExamStatus.EMPTY)
        }
        val items = mutableListOf<T>()
        for (row in rows) {
            if (row.cells.size < names.size || row.cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) }) {
                return failure(JwxtExamStatus.PROTOCOL_ERROR)
            }
            items += Fields(names, row.cells).mapRow() ?: return failure(JwxtExamStatus.PROTOCOL_ERROR)
        }
        return JwxtExamTable(JwxtExamStatus.SUCCESS, items)
    }

    private class Fields(private val headers: List<String>, private val cells: List<JwxtHtmlCell>) {
        fun cell(vararg labels: String, fallback: Int = -1): String {
            val index = labels.firstNotNullOfOrNull { label ->
                headers.indexOf(normalizeHeader(label)).takeIf { it >= 0 }
            } ?: fallback
            return inline(cells.getOrNull(index)?.text.orEmpty())
        }
    }

    private fun pageError(html: String) = when {
        html.length > MAX_HTML -> JwxtExamStatus.PROTOCOL_ERROR
        JwxtHtmlLite.isCasLoginStub(html) -> JwxtExamStatus.AUTH_REQUIRED
        else -> null
    }

    private fun inline(value: String) = value.replace(Regex("\\s+"), " ").trim()
    private fun normalizeHeader(value: String) = value.replace(Regex("[\\s：:]+"), "").trim()
}
