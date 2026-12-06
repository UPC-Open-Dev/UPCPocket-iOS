// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import io.ktor.http.Parameters
import io.ktor.http.parseQueryString

internal object JwxtAcademicProtocol {
    private val course = setOf("课程名称", "课程名")
    private val grade = setOf("成绩", "总评成绩", "总成绩")
    private val requiredCredits = setOf("要求学分", "应修学分")
    private val earnedCredits = setOf("已修学分", "获得学分")
    private val detailNames = setOf("xs0101id", "jx0404id", "cj0708id", "zcj")
    private val detailLink = Regex("""pscj_list\.do\?([^"'\s)]+)""", RegexOption.IGNORE_CASE)
    private val separator = Regex("-{4,}")
    private val whitespace = Regex("[\\s\\u00a0]+")

    fun requirePage(html: String) {
        if (html.isBlank() || html.length > 2 * 1024 * 1024) fail(PocketError.PROTOCOL)
        if (JwxtHtmlLite.isCasLoginStub(html)) fail(PocketError.AUTH_REQUIRED)
    }

    fun gradeOptions(html: String): JwxtAcademicOptions {
        requirePage(html)
        val terms = JwxtHtmlLite.extractSelectOptions(html, "kksj")
            .ifEmpty { JwxtHtmlLite.extractSelectOptions(html, "xnxq01id") }
        val modes = JwxtHtmlLite.extractSelectOptions(html, "xsfs")
        if (terms.isEmpty() && modes.isEmpty()) fail(PocketError.PROTOCOL)
        return JwxtAcademicOptions(
            terms.ifEmpty { listOf(JwxtOption("", "全部学期")) },
            modes.ifEmpty { listOf(JwxtOption("all", "显示全部成绩", true), JwxtOption("max", "显示最好成绩")) },
        )
    }

    fun selectionOptions(html: String): JwxtAcademicOptions {
        requirePage(html)
        val terms = JwxtHtmlLite.extractSelectOptions(html, "xnxqid")
            .ifEmpty { JwxtHtmlLite.extractSelectOptions(html, "xnxq01id") }
        if (terms.isEmpty()) fail(PocketError.PROTOCOL)
        return JwxtAcademicOptions(terms)
    }

    fun grades(html: String): Pair<JwxtAcademicPage, Map<JwxtAcademicRow, Parameters>> {
        val table = findTable(html, "dataList", course, grade)
        val links = mutableMapOf<JwxtAcademicRow, Parameters>()
        val rows = table.rows.map { cells ->
            val detail = cells.firstNotNullOfOrNull { parseDetailLink(it.rawHtml) }
            table.row(cells, course, hasDetail = detail != null).also { row ->
                if (detail != null) links[row] = detail
            }
        }
        val plain = JwxtHtmlLite.inlineText(html)
        val summary = listOf(
            "平均学分绩点" to Regex("平均学分绩点[：:\\s]*([0-9]+(?:\\.[0-9]+)?)"),
            "学分绩" to Regex("必修平均学分绩[：:\\s]*([0-9]+(?:\\.[0-9]+)?)"),
        ).mapNotNull { (label, pattern) ->
            val match = pattern.find(plain) ?: if (label == "学分绩") {
                Regex("(?<!平均)学分绩[：:\\s]*([0-9]+(?:\\.[0-9]+)?)").find(plain)
            } else null
            match?.let { JwxtAcademicField(label, it.groupValues[1]) }
        }
        return JwxtAcademicPage(listOf(JwxtAcademicGroup("", rows)), summary) to links
    }

    private fun parseDetailLink(raw: String): Parameters? {
        val match = detailLink.find(raw) ?: return null
        val query = JwxtHtmlLite.decodeEntities(match.groupValues[1])
        val decoded = try {
            parseQueryString(query, limit = 8)
        } catch (_: IllegalArgumentException) {
            return null
        }
        if (!detailNames.containsAll(decoded.names()) || decoded.names().any { decoded.getAll(it)?.size != 1 }) return null
        if (decoded["xs0101id"].isNullOrBlank() || decoded["jx0404id"].isNullOrBlank()) return null
        return io.ktor.http.parameters {
            detailNames.forEach { append(it, decoded[it].orEmpty()) }
        }
    }

    fun gradeDetail(html: String, title: String): JwxtAcademicPage {
        val table = findTable(html, "dataList", setOf("平时成绩", "期中成绩", "期末成绩"), grade)
        return JwxtAcademicPage(listOf(JwxtAcademicGroup(title, table.rows.map { table.row(it, emptySet()) })))
    }

    fun courseTable(html: String, kind: JwxtAcademicPageKind): JwxtAcademicPage {
        val markers = when (kind) {
            JwxtAcademicPageKind.EXECUTION_PLAN -> setOf("开课学期", "课程性质", "开课单位")
            JwxtAcademicPageKind.SELECTIONS -> setOf("课程编号", "教学班", "上课班级")
            JwxtAcademicPageKind.PRE_SELECTIONS -> setOf("课程组", "学分要求", "已选人数")
            JwxtAcademicPageKind.TEACHING_PROGRESS -> setOf("教师", "授课教师", "上课人数")
            else -> fail(PocketError.INVALID_INPUT)
        }
        val table = findTable(html, "dataList", course, markers, allowUnmarkedTable = kind != JwxtAcademicPageKind.EXECUTION_PLAN)
        return JwxtAcademicPage(listOf(JwxtAcademicGroup("", table.rows.map { table.row(it, course) })))
    }

    fun profile(html: String, expectedStudent: String): JwxtAcademicPage {
        requirePage(html)
        val identity = JwxtExamProtocol.parseIdentity(html)
        if (identity.status != JwxtExamStatus.SUCCESS || identity.studentId != expectedStudent) fail(PocketError.AUTH_REQUIRED)
        val table = JwxtHtmlLite.findTableById(html, "xjkpTable") ?: fail(PocketError.PROTOCOL)
        val labels = setOf(
            "姓名", "学号", "学院", "院系", "专业", "专业方向", "班级", "行政班级", "年级", "学制",
            "学籍状态", "在校状态", "培养层次", "层次", "培养方式", "校区", "入学日期", "入学时间",
        )
        val profile = linkedMapOf<String, String>()
        for (row in table.rows) {
            val texts = row.cells.map { inline(it.text) }
            for ((index, text) in texts.withIndex()) {
                val colon = text.indexOfAny(charArrayOf('：', ':'))
                val label = key(if (colon < 0) text else text.take(colon))
                if (label !in labels) continue
                val value = if (colon < 0 || colon == text.lastIndex) texts.getOrNull(index + 1).orEmpty()
                    else text.substring(colon + 1).trim()
                if (value.isNotBlank() && key(value) !in labels) if (label !in profile) profile[label] = value
            }
        }
        return JwxtAcademicPage(emptyList(), summary = fields(*profile.toList().toTypedArray()))
    }

    fun profileRecords(html: String, kind: JwxtAcademicPageKind): JwxtAcademicPage {
        val (titles, markers) = when (kind) {
            JwxtAcademicPageKind.GRADUATION -> (course + "课程") to setOf("学分", "课程体系", "总成绩")
            JwxtAcademicPageKind.WARNINGS -> setOf("预警名称", "名称") to setOf("预警学期", "预警条件", "处理结果", "提示信息")
            JwxtAcademicPageKind.STATUS_CHANGES -> setOf("异动类别", "异动类型") to setOf("原班级", "原学籍", "新班级", "审核状态")
            else -> fail(PocketError.INVALID_INPUT)
        }
        val table = findTable(
            html, "dataList", titles, markers, allowUnmarkedTable = true,
            allowTableNotes = kind == JwxtAcademicPageKind.STATUS_CHANGES,
        )
        return JwxtAcademicPage(
            listOf(JwxtAcademicGroup("", table.rows.map { table.row(it, titles) })),
            summary = table.notes.map { JwxtAcademicField("校方说明", it) },
        )
    }

    fun notices(html: String, kind: JwxtAcademicPageKind, page: Int): JwxtAcademicPage {
        val (titles, markers) = when (kind) {
            JwxtAcademicPageKind.ANNOUNCEMENTS -> setOf("标题", "公告标题") to setOf("发布人", "发送人", "发布时间", "发送时间", "状态")
            JwxtAcademicPageKind.MESSAGES -> setOf("业务名称", "名称") to setOf("消息内容", "内容", "推送时间", "发送时间")
            JwxtAcademicPageKind.LEAVES -> setOf("留言标题", "标题") to setOf("发送人", "发送时间", "留言类别")
            else -> fail(PocketError.INVALID_INPUT)
        }
        val table = findTable(html, "dataList", titles, markers, allowUnmarkedTable = true)
        val total = Regex("""(?:totalPages|pageCount)\s*[=:]\s*(\d+)|共\s*(\d+)\s*页""")
            .find(html)?.let { it.groupValues[1].ifEmpty { it.groupValues[2] }.toIntOrNull() }
        val more = total != null && page < minOf(total, 1000)
        return JwxtAcademicPage(
            listOf(JwxtAcademicGroup("", table.rows.map { table.row(it, titles) })),
            pageNumber = page,
            hasNextPage = more,
        )
    }

    fun completionForm(html: String): Pair<String?, Parameters> {
        requirePage(html)
        val inputs = JwxtHtmlLite.extractInputValues(html)
        val majors = JwxtHtmlLite.extractSelectOptions(html, "ndzydm").filter { it.value.isNotBlank() }
        val selected = majors.firstOrNull { it.selected } ?: majors.firstOrNull()
        val major = selected?.value ?: inputs["ndzydm"]?.takeIf { it.isNotBlank() } ?: fail(PocketError.PROTOCOL)
        val plan = inputs["jx0301zxjhid"] ?: JwxtHtmlLite.extractSelectOptions(html, "jx0301zxjhid")
            .firstOrNull { it.selected }?.value.orEmpty()
        val form = io.ktor.http.parameters {
            append("ndzydm", major)
            append("jx0301zxjhid", plan)
            inputs["nj"]?.takeIf { it.isNotBlank() }?.let { append("nj", it) }
            inputs["yxdm"]?.takeIf { it.isNotBlank() }?.let { append("yxdm", it) }
        }
        return selected?.label to form
    }

    fun completion(html: String, major: String?): JwxtAcademicPage {
        requirePage(html)
        val groups = JwxtHtmlLite.findAllTables(html).mapNotNull { table ->
            val header = table.rows.firstOrNull { it.cells.isNotEmpty() } ?: return@mapNotNull null
            val names = header.cells.map { key(it.text) }
            when {
                names.any { it in course } -> {
                    val matched = matchedTable(table, course, allowFooters = true) ?: fail(PocketError.PROTOCOL)
                    JwxtAcademicGroup("课程明细", matched.rows.map { matched.row(it, course) })
                }
                names.any { it in requiredCredits || it in earnedCredits } -> {
                    val matched = matchedTable(table, requiredCredits + earnedCredits, allowFooters = true) ?: fail(PocketError.PROTOCOL)
                    val category = names.first()
                    JwxtAcademicGroup(header.cells.first().text, matched.rows.map { matched.row(it, setOf(category)) })
                }
                else -> null
            }
        }
        if (groups.isEmpty() && !JwxtHtmlLite.isExplicitEmptyMessage(JwxtHtmlLite.inlineText(html))) fail(PocketError.PROTOCOL)
        val summary = major?.let { listOf(JwxtAcademicField("培养方案", it)) }.orEmpty()
        return JwxtAcademicPage(groups, summary)
    }

    fun timetable(html: String): JwxtAcademicPage {
        requirePage(html)
        val table = JwxtHtmlLite.findTableById(html, "timetable") ?: fail(PocketError.PROTOCOL)
        val grid = table.expandGrid()
        val headers = grid.firstOrNull()?.drop(1)?.map { it?.text.orEmpty() } ?: fail(PocketError.PROTOCOL)
        if (headers.size !in 7..8) fail(PocketError.PROTOCOL)
        val weekdayFallback = listOf("星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六")
        val groups = (0..6).mapNotNull { day ->
            val courses = grid.drop(1).flatMap { row ->
                val period = row.firstOrNull()?.text.orEmpty()
                val cell = row.getOrNull(day + 1) ?: return@flatMap emptyList()
                if (period.isBlank() || "备注" in period) emptyList() else scheduleBlocks(cell.rawHtml, period)
            }
            if (courses.isEmpty()) null else JwxtAcademicGroup(headers[day].ifBlank { weekdayFallback[day] }, courses)
        }.toMutableList()
        for ((id, title) in listOf("dataTables" to "未排课课程", "dataTables2" to "已排课课程")) {
            val list = JwxtHtmlLite.findTableById(html, id) ?: continue
            val matched = matchedTable(list, course) ?: fail(PocketError.PROTOCOL)
            if (matched.rows.isNotEmpty()) groups += JwxtAcademicGroup(title, matched.rows.map { matched.row(it, course) })
        }
        return JwxtAcademicPage(groups, options = scheduleOptions(html, timetable = true))
    }

    fun classroomGrid(html: String): JwxtAcademicPage {
        requirePage(html)
        val table = JwxtHtmlLite.findTableById(html, "timetable") ?: fail(PocketError.PROTOCOL)
        val grid = table.expandGrid()
        val header = grid.firstOrNull() ?: fail(PocketError.PROTOCOL)
        if (header.size < 2) fail(PocketError.PROTOCOL)
        val groups = grid.drop(1).mapNotNull { row ->
            val room = row.firstOrNull()?.text.orEmpty()
            if (room.isBlank() || JwxtHtmlLite.isExplicitEmptyMessage(room)) return@mapNotNull null
            val courses = (1 until header.size).flatMap { column ->
                val day = header[column]?.text.orEmpty()
                val blocks = scheduleBlocks(row.getOrNull(column)?.rawHtml.orEmpty(), "")
                blocks.map { block ->
                    JwxtAcademicRow(block.title, fields("时间" to day) + block.fields)
                }
            }
            if (courses.isEmpty()) null else JwxtAcademicGroup(room, courses)
        }
        return JwxtAcademicPage(groups)
    }

    private fun scheduleBlocks(raw: String, period: String): List<JwxtAcademicRow> {
        val clean = JwxtHtmlLite.stripCommentsAndScripts(raw)
        val containers = JwxtHtmlLite.findElementsByClass(clean, "div", "kbcontent1")
            .ifEmpty { JwxtHtmlLite.findElementsByClass(clean, "div", "kbcontent") }
        val blocks = containers.flatMap { container ->
            val boxes = JwxtHtmlLite.findElementsByClass(container, "div", "item-box")
            if (boxes.isEmpty()) listOf(container) else boxes + listOf(boxes.fold(container) { rest, box -> rest.replace(box, "") })
        }.ifEmpty { listOf(clean) }
        return blocks.flatMap { block ->
            separator.split(block).mapNotNull { segment ->
                val lines = JwxtHtmlLite.htmlToText(segment).lines().map(::inline).filter { it.isNotBlank() }
                if (lines.isEmpty()) return@mapNotNull null
                val teacher = font(segment, "教师", "老师")
                val week = font(segment, "周次(节次)", "周次节次")
                val room = font(segment, "教室")
                val title = lines.firstOrNull { it !in listOf(teacher, week, room) } ?: return@mapNotNull null
                val fields = fields("大节" to period, "周次与节次" to week, "教师" to teacher, "上课地点" to room)
                val notes = lines.drop(1).filter { it !in listOf(teacher, week, room) }
                JwxtAcademicRow(title, fields + fields("备注" to notes.joinToString(" · ")))
            }
        }.distinctBy { row -> row.title to row.fields.map { it.title to it.value } }
    }

    private fun font(raw: String, vararg names: String): String = names.firstNotNullOfOrNull { name ->
        JwxtHtmlLite.findElementsWithAttr(raw, "font", "title", name).firstOrNull()?.let(JwxtHtmlLite::inlineText)
    }.orEmpty()

    fun calendar(html: String): JwxtAcademicPage {
        requirePage(html)
        val table = JwxtHtmlLite.findTableById(html, "kbtable") ?: fail(PocketError.PROTOCOL)
        val header = table.rows.firstOrNull()?.cells ?: fail(PocketError.PROTOCOL)
        if (header.size < 8) fail(PocketError.PROTOCOL)
        val fallback = listOf("星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六")
        val days = header.drop(1).take(7).mapIndexed { i, cell -> cell.text.ifBlank { fallback[i] } }
        val rows = table.rows.drop(1).filterNot { it.isHeaderRow }.mapNotNull { row ->
            if (row.cells.isEmpty() || row.cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) }) return@mapNotNull null
            val week = row.cells.first().text
            if (week.isBlank() || row.cells.size < 8) fail(PocketError.PROTOCOL)
            val title = if (week.all(Char::isDigit)) "第${week}周" else week
            val dates = days.mapIndexed { i, day -> JwxtAcademicField(day, row.cells[i + 1].text) }.filter { it.value.isNotBlank() }
            JwxtAcademicRow(title, dates + fields("备注" to row.cells.getOrNull(8)?.text.orEmpty()))
        }
        return JwxtAcademicPage(listOf(JwxtAcademicGroup("", rows)), options = scheduleOptions(html, timetable = false))
    }

    private fun scheduleOptions(html: String, timetable: Boolean) = JwxtAcademicOptions(
        JwxtHtmlLite.extractSelectOptions(html, "xnxq01id").filter { it.value.isNotBlank() },
        if (timetable) JwxtHtmlLite.extractSelectOptions(html, "zc") else emptyList(),
    )

    private fun findTable(
        html: String, id: String, vararg required: Set<String>, allowUnmarkedTable: Boolean = false,
        allowTableNotes: Boolean = false,
    ): Table {
        requirePage(html)
        val named = JwxtHtmlLite.findTableById(html, id)
        if (named != null) return matchedTable(named, *required, allowFooters = allowTableNotes) ?: fail(PocketError.PROTOCOL)
        return JwxtHtmlLite.findAllTables(html).firstNotNullOfOrNull { table ->
            if (allowUnmarkedTable || table.className.orEmpty().contains("layui-table", true)) {
                matchedTable(table, *required, allowFooters = allowTableNotes)
            } else null
        } ?: fail(PocketError.PROTOCOL)
    }

    private fun matchedTable(
        table: JwxtHtmlTable, vararg required: Set<String>, allowFooters: Boolean = false,
    ): Table? {
        val index = table.rows.indexOfFirst { row ->
            val names = row.cells.map { key(it.text) }
            required.all { aliases -> aliases.any { key(it) in names } }
        }
        if (index < 0) return null
        val headers = table.rows[index].cells.map { inline(it.text) }
        val bodyRows = table.rows.drop(index + 1).filterNot { it.isHeaderRow || it.cells.isEmpty() }
        if (bodyRows.size == 1 && bodyRows.single().cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) }) {
            return Table(headers, emptyList())
        }
        // Completion and status-change reports use one-cell captions in otherwise recognized tables.
        val (captions, records) = if (allowFooters && headers.size > 1) {
            bodyRows.partition { it.cells.size == 1 }
        } else emptyList<JwxtHtmlRow>() to bodyRows
        if (records.any { row -> row.cells.size != headers.size || row.cells.any { JwxtHtmlLite.isExplicitEmptyMessage(it.text) } }) {
            fail(PocketError.PROTOCOL)
        }
        val notes = captions.map { inline(it.cells.single().text) }.filter { it.isNotBlank() }
        return Table(headers, records.map { it.cells }, notes)
    }

    private class Table(
        val headers: List<String>,
        val rows: List<List<JwxtHtmlCell>>,
        val notes: List<String> = emptyList(),
    ) {
        fun row(cells: List<JwxtHtmlCell>, titles: Set<String>, hasDetail: Boolean = false): JwxtAcademicRow {
            val index = headers.indexOfFirst { key(it) in titles }
            val title = cells.getOrNull(index)?.text?.let(::inline).orEmpty()
            val fields = headers.indices.mapNotNull { i ->
                val name = headers[i]
                val value = inline(cells[i].text)
                if (i != index && key(name) !in setOf("", "序号", "操作", "查看") && value.isNotEmpty()) {
                    JwxtAcademicField(name, value)
                } else null
            }
            return JwxtAcademicRow(title, fields, hasDetail)
        }
    }

    private fun fields(vararg pairs: Pair<String, String>) =
        pairs.filter { it.second.isNotBlank() }.map { JwxtAcademicField(it.first, it.second) }

    private fun inline(value: String) = value.replace(whitespace, " ").trim()
    private fun key(value: String) = inline(value).filterNot { it.isWhitespace() || it == ':' || it == '：' }
}
