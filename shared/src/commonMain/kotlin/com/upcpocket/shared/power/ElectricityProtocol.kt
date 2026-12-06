package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail

internal class ElectricityForm(
    val viewState: String,
    val viewStateGenerator: String,
    val eventValidation: String,
    val buildings: List<String>,
)

class ElectricityCandidate internal constructor(
    val systemNo: String,
    val building: String,
    val room: String,
)

class ElectricityReading internal constructor(
    val building: String,
    val room: String,
    val systemNo: String,
    val kwh: String,
)

class ElectricityQueryResult internal constructor(
    val reading: ElectricityReading?,
    val candidates: List<ElectricityCandidate>,
)

/**
 * Tangdaowan dorm electricity WebForms parser (`dfcz.upc.edu.cn/ShiYou/Default.aspx`).
 */
internal object ElectricityProtocol {
    const val PAGE_URL = "http://dfcz.upc.edu.cn/ShiYou/Default.aspx"
    const val FORM_PAGE_URL = "$PAGE_URL?code=0"

    fun parseForm(html: String): ElectricityForm {
        if (html.contains("open.weixin.qq.com") && !html.contains("id=\"form1\"", ignoreCase = true)) {
            fail(PocketError.AUTH_REQUIRED)
        }
        val viewState = hidden(html, "__VIEWSTATE")
        val generator = hidden(html, "__VIEWSTATEGENERATOR") ?: ""
        val validation = hidden(html, "__EVENTVALIDATION")
        if (viewState == null || validation == null || !html.contains("id=\"form1\"", ignoreCase = true)) {
            fail(PocketError.PROTOCOL)
        }
        val buildings = OPTION_VALUE.findAll(html)
            .map { decodeEntities(it.groupValues[1]).trim() }
            .filter { it.isNotEmpty() }
            .toList()
        if (buildings.isEmpty()) {
            fail(PocketError.PROTOCOL)
        }
        return ElectricityForm(viewState, generator, validation, buildings)
    }

    /**
     * Parses query HTML while guarding against upstream fuzzy room matching.
     */
    fun parseResult(html: String, requestedRoom: String): ElectricityQueryResult {
        if (html.contains("open.weixin.qq.com") && !html.contains("id=\"form1\"", ignoreCase = true)) {
            fail(PocketError.AUTH_REQUIRED)
        }
        val requested = requestedRoom.trim()
        val grid = parseGrid(html)
        val candidates = parseCandidates(html)

        if (candidates.isNotEmpty()) {
            val exact = candidates.filter { it.room.trim() == requested }
            val plotted = grid
            val consistent = plotted == null || plotted.room.trim().isEmpty() || plotted.room.trim() == requested
            if (exact.size == 1 && consistent) {
                val hit = exact.single()
                val kwh = plotted?.kwh ?: fail(PocketError.CACHE_MISSING)
                return ElectricityQueryResult(
                    reading = ElectricityReading(
                        building = hit.building,
                        room = hit.room,
                        systemNo = hit.systemNo,
                        kwh = kwh,
                    ),
                    candidates = emptyList(),
                )
            }
            return ElectricityQueryResult(reading = null, candidates = candidates)
        }

        if (grid != null) {
            if (grid.room.isNotBlank() && grid.room.trim() != requested) {
                return ElectricityQueryResult(
                    reading = null,
                    candidates = listOf(
                        ElectricityCandidate(
                            systemNo = grid.systemNo,
                            building = grid.building,
                            room = grid.room,
                        ),
                    ),
                )
            }
            return ElectricityQueryResult(
                reading = ElectricityReading(
                    building = grid.building,
                    room = grid.room.ifBlank { requested },
                    systemNo = grid.systemNo,
                    kwh = grid.kwh,
                ),
                candidates = emptyList(),
            )
        }

        if (html.contains("楼列表为空")) {
            fail(PocketError.PROTOCOL)
        }
        fail(PocketError.CACHE_MISSING)
    }

    fun parseCandidates(html: String): List<ElectricityCandidate> {
        val table = tableById(html, "yonghuGridView") ?: return emptyList()
        val rows = TABLE_ROW.findAll(table).map { it.groupValues[1] }.toList()
        val result = ArrayList<ElectricityCandidate>()
        for (row in rows) {
            val cells = cells(row)
            if (cells.size < 3) continue
            if (cells.any { it.contains("系统编号") }) continue
            val systemNo = cells[0].trim()
            val building = cells[1].trim()
            val room = cells[2].trim()
            if (systemNo.isEmpty() || room.isEmpty()) continue
            result += ElectricityCandidate(systemNo = systemNo, building = building, room = room)
        }
        return result
    }

    fun parseKwh(raw: String): String {
        val text = decodeEntities(raw).replace("\u00a0", " ").trim()
        val match = KWH_TEXT.find(text) ?: fail(PocketError.PROTOCOL)
        val numeric = match.groupValues[1]
        if (!QUERIED_KWH.matches(numeric)) fail(PocketError.PROTOCOL)
        return numeric
    }

    private fun parseGrid(html: String): ElectricityReading? {
        val table = tableById(html, "yongdianGrid") ?: return null
        val cells = cells(table)
        val labelIndex = cells.indexOfFirst { it.contains("当前剩余电量") }
        if (labelIndex < 0 || labelIndex + 1 >= cells.size) {
            fail(PocketError.PROTOCOL)
        }
        val raw = cells[labelIndex + 1]
        val hidden = cells.drop(labelIndex + 2).filter { it.isNotBlank() }
        return ElectricityReading(
            building = "",
            room = hidden.getOrNull(1).orEmpty(),
            systemNo = hidden.getOrNull(0).orEmpty(),
            kwh = parseKwh(raw),
        )
    }

    private fun hidden(html: String, name: String): String? {
        val escaped = Regex.escape(name)
        val nameFirst = Regex("name=\"$escaped\"[^>]*value=\"([^\"]*)\"", RegexOption.IGNORE_CASE).find(html)
        if (nameFirst != null) return decodeEntities(nameFirst.groupValues[1])
        val valueFirst = Regex("value=\"([^\"]*)\"[^>]*name=\"$escaped\"", RegexOption.IGNORE_CASE).find(html)
        return valueFirst?.let { decodeEntities(it.groupValues[1]) }
    }

    private fun tableById(html: String, id: String): String? {
        val open = Regex("<table[^>]*id=\"${Regex.escape(id)}\"[^>]*>", RegexOption.IGNORE_CASE).find(html)
            ?: return null
        val end = html.indexOf("</table>", open.range.last, ignoreCase = true)
        if (end < 0) return null
        return html.substring(open.range.first, end)
    }

    private fun cells(fragment: String): List<String> =
        CELL.findAll(fragment).map { stripTags(it.groupValues[1]) }.toList()

    private fun stripTags(raw: String): String =
        decodeEntities(HTML_TAG.replace(raw, " "))
            .replace('\u00a0', ' ')
            .replace(WHITESPACE, " ")
            .trim()

    internal fun decodeEntities(raw: String): String = raw
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")

    internal val QUERIED_KWH = Regex("[0-9]{1,16}(?:\\.[0-9]{1,8})?")
    private val OPTION_VALUE = Regex("<option\\b[^>]*\\bvalue=\"([^\"]+)\"", RegexOption.IGNORE_CASE)
    private val TABLE_ROW = Regex("<tr[^>]*>([\\s\\S]*?)</tr>", RegexOption.IGNORE_CASE)
    private val CELL = Regex("<td[^>]*>([\\s\\S]*?)</td>", RegexOption.IGNORE_CASE)
    private val HTML_TAG = Regex("<[^>]+>")
    private val WHITESPACE = Regex("\\s+")
    private val KWH_TEXT = Regex("^([0-9]+(?:\\.[0-9]+)?)\\s*度$")
}
