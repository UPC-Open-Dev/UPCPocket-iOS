// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

/** Pure parsing of the individual profile, exam query and one exam arrangement table. */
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

    fun parseArrangements(html: String): JwxtExamResult {
        fun failure(status: JwxtExamStatus) = JwxtExamResult(status, emptyList())
        if (JwxtHtmlLite.isCasLoginStub(html)) return failure(JwxtExamStatus.AUTH_REQUIRED)
        if (html.length > MAX_HTML) return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val table = JwxtHtmlLite.findTableById(html, "dataList")
            ?: JwxtHtmlLite.findAllTables(html).firstOrNull { it.className?.contains("layui-table", true) == true }
            ?: return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val header = table.rows.firstOrNull() ?: return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val names = header.cells.map { normalizeHeader(it.text) }
        // A recognizable exam header is required before an empty table can be trusted.
        if ("课程名称" !in names || "考试时间" !in names) return failure(JwxtExamStatus.PROTOCOL_ERROR)
        val rows = table.rows.drop(1).filterNot { it.isHeaderRow }
        if (rows.isEmpty() || (rows.size == 1 && rows.single().cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) })) return failure(JwxtExamStatus.EMPTY)
        val items = mutableListOf<JwxtExamArrangement>()
        for (row in rows) {
            if (row.cells.size < names.size || row.cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) }) return failure(JwxtExamStatus.PROTOCOL_ERROR)
            fun cell(vararg labels: String, fallback: Int): String {
                val index = labels.firstNotNullOfOrNull { label -> names.indexOf(normalizeHeader(label)).takeIf { it >= 0 } } ?: fallback
                return inline(row.cells.getOrNull(index)?.text.orEmpty())
            }
            val item = JwxtExamArrangement(
                cell("校区", fallback = 1), cell("考试校区", fallback = 2), cell("场次", fallback = 3),
                cell("课程编号", fallback = 4), cell("课程名称", fallback = 5), cell("授课教师", "教师", fallback = 6),
                cell("考试时间", fallback = 7), cell("考场", fallback = 8), cell("座位号", fallback = 9),
                cell("准考证号", fallback = 10), cell("备注", fallback = 11),
            )
            if (item.courseName.isBlank()) return failure(JwxtExamStatus.PROTOCOL_ERROR)
            items += item
        }
        return JwxtExamResult(JwxtExamStatus.SUCCESS, items)
    }

    private fun inline(value: String) = value.replace(Regex("\\s+"), " ").trim()
    private fun normalizeHeader(value: String) = value.replace(Regex("[\\s：:]+"), "").trim()
}
