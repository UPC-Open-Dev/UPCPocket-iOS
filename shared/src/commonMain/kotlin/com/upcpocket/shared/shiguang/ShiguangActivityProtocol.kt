package com.upcpocket.shared.shiguang

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import io.ktor.http.URLProtocol
import io.ktor.http.Url
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

// Read-only activity parsing adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107,
// feature/shiguang/ShiguangProtocol.kt (MIT); that parser credits UPC-MCP shiguang.py
// 948f5f21ad7a12fd94b53403a07ac867209f7700, MIT, Copyright (c) 2026 3beuml.
internal object ShiguangActivityProtocol {
    const val LIST_PATH = "/actvMng/actvMngFront!jumpActvCampListPageForWeb.action"
    const val ACTIVITY_DETAIL_PATH = "/actvMng/actvMngFront!jumpActvCampViewPageForWeb.action"
    const val PRACTICE_DETAIL_PATH = "/actvMng/actvMngFront!jumpSocialPracticeViewPageForWeb.action"
    private const val ID_KEY = "actvModel.activityId"
    private val validId = Regex("[0-9]{1,20}")
    private val listFields = listOf("报名截止时间", "报名时间", "活动时间", "分类", "地点", "学时", "学分")
    private val detailFields = setOf("归属组织", "活动分类", "活动标签", "组织形式", "培养目标", "能力指标", "活动地点", "报名时间", "活动时间", "活动院系", "活动年级", "学时", "学分")

    fun listParameters(page: Int, keyword: String): Map<String, String> {
        if (page !in 1..5000 || keyword.length > 40 || (keyword.isNotEmpty() && keyword.isBlank()) ||
            keyword.any { it <= '\u001f' || it == '\u007f' }) fail(PocketError.INVALID_INPUT)
        return buildMap { put("page", page.toString()); put("oper", "1"); if (keyword.isNotEmpty()) put("searchWord", keyword) }
    }

    fun detailRequest(activity: ShiguangActivity): ShiguangActivityRequest {
        if (!validId.matches(activity.id)) fail(PocketError.INVALID_INPUT)
        val path = when (activity.kind) {
            ShiguangActivityKind.ACTIVITY -> ACTIVITY_DETAIL_PATH
            ShiguangActivityKind.SOCIAL_PRACTICE -> PRACTICE_DETAIL_PATH
        }
        return ShiguangActivityRequest(path, mapOf(ID_KEY to activity.id))
    }

    /** A valid empty container is distinct from an expired session or an unexpected page. */
    fun list(html: String, page: Int): ShiguangActivityPage {
        if (page !in 1..5000) fail(PocketError.INVALID_INPUT)
        val root = tree(html)
        val containers = root.walk().filter { "active_2_list" in it.classes }.toList()
        if (containers.size != 1) fail(PocketError.PROTOCOL)
        val container = containers.single()
        val cards = container.walk().filter { "li" in it.classes }.toList()
        if (cards.isEmpty() && container.walk().any { it.tag == "li" }) fail(PocketError.PROTOCOL)
        val items = cards.map { card ->
            val link = card.walk().firstOrNull { it.tag == "a" && "ellipsis" in it.classes }
                ?: card.walk().firstOrNull { it.tag == "a" && "more" in it.classes } ?: fail(PocketError.PROTOCOL)
            val more = card.walk().firstOrNull { it.tag == "a" && "more" in it.classes } ?: link
            val target = detailTarget(more.attrs["href"].orEmpty()) ?: detailTarget(link.attrs["href"].orEmpty()) ?: fail(PocketError.PROTOCOL)
            val title = link.text().takeIf { it.isNotBlank() && it.length <= 512 } ?: fail(PocketError.PROTOCOL)
            ShiguangActivity(target.first, target.second, title, fields(card.text(), listFields))
        }
        if (items.isEmpty()) {
            if (container.walk().any { it.tag == "a" && ("ellipsis" in it.classes || "more" in it.classes) }) fail(PocketError.PROTOCOL)
            val text = container.text()
            if (text.isNotEmpty() && !emptyMessage.matches(text)) fail(PocketError.PROTOCOL)
        }
        val pagesMatch = pageCount.findAll(root.text()).toList()
        if (pagesMatch.size > 1) fail(PocketError.PROTOCOL)
        val pages = pagesMatch.singleOrNull()?.groupValues?.get(1)?.toIntOrNull()
        if (pagesMatch.isNotEmpty() && (pages == null || pages !in 0..5000 || (items.isNotEmpty() && pages < page))) fail(PocketError.PROTOCOL)
        return ShiguangActivityPage(page, pages, items)
    }

    fun detail(html: String): ShiguangActivityDetail {
        val root = tree(html)
        val containers = root.walk().filter { "activeD_l" in it.classes }.toList()
        if (containers.size != 1) fail(PocketError.PROTOCOL)
        val left = containers.single()
        val title = left.findClass("t2")?.text()?.takeIf { it.isNotBlank() && it.length <= 512 } ?: fail(PocketError.PROTOCOL)
        val parsed = linkedMapOf<String, String>()
        left.walk().filter { "li" in it.classes }.forEach { node ->
            val match = detailField.find(node.text())
            if (match != null && match.groupValues[1].trim() in detailFields) parsed[match.groupValues[1].trim()] = clean(match.groupValues[2])
        }
        return ShiguangActivityDetail(title, left.findClass("djs")?.text()?.takeIf { it.isNotBlank() }, parsed)
    }

    private fun detailTarget(raw: String): Pair<String, ShiguangActivityKind>? {
        val href = raw.trim()
        if (href.isEmpty() || href.length > 4096 || href.startsWith("//") || href.any { it <= ' ' || it == '\\' || it == '\u007f' }) return null
        val full = when {
            href.startsWith("https://", true) || href.startsWith("http://", true) -> href
            href.startsWith('/') -> "https://dekt.upc.edu.cn$href"
            href.startsWith("actvMng/") -> "https://dekt.upc.edu.cn/$href"
            else -> return null
        }
        val url = runCatching { Url(full) }.getOrNull() ?: return null
        if (!url.host.equals("dekt.upc.edu.cn", true) || url.user != null || url.password != null || url.fragment.isNotEmpty() ||
            !((url.protocol == URLProtocol.HTTPS && url.port == 443) || (url.protocol == URLProtocol.HTTP && url.port == 80)) || '%' in url.encodedPath) return null
        val kind = when (url.encodedPath) {
            ACTIVITY_DETAIL_PATH -> ShiguangActivityKind.ACTIVITY
            PRACTICE_DETAIL_PATH -> ShiguangActivityKind.SOCIAL_PRACTICE
            else -> return null
        }
        if (url.parameters.names() != setOf(ID_KEY)) return null
        val id = url.parameters.getAll(ID_KEY)?.singleOrNull()?.takeIf(validId::matches) ?: return null
        return id to kind
    }

    private fun fields(text: String, labels: List<String>): Map<String, String> = buildMap {
        labels.forEach { label -> Regex("${Regex.escape(label)}\\s*[：:]\\s*([^\\n]+)").find(text)?.let { put(label, clean(it.groupValues[1])) } }
    }
}

private val emptyMessage = Regex("\\s*(?:(?:暂无|没有|无)(?:活动|数据|记录|更多活动)?[！!。.]?|共\\s*0\\s*页)\\s*")
private val pageCount = Regex("共\\s*([0-9]+)\\s*页")
private val detailField = Regex("^([^：:]{1,24})[：:]\\s*([\\s\\S]+)$")

private fun tree(html: String): Node {
    if (html.length > 3_000_000) fail(PocketError.PROTOCOL)
    val head = html.take(30_000).lowercase()
    if (Regex("(?:id\\s*=\\s*['\"]loginform|name\\s*=\\s*['\"]execution|type\\s*=\\s*['\"]password)").containsMatchIn(head) &&
        ("cas/login" in head || "统一身份认证" in head || "caslogin.jsp" in head)) fail(PocketError.AUTH_REQUIRED)
    if (html.trimStart().startsWith('{')) {
        val root = runCatching { Json.parseToJsonElement(html) as? JsonObject }.getOrNull()
        if ((root?.get("sessionOutFlag") as? JsonPrimitive)?.contentOrNull.equals("true", true)) fail(PocketError.AUTH_REQUIRED)
        fail(PocketError.PROTOCOL)
    }
    val root = Node("root")
    val stack = mutableListOf(root)
    val sanitized = html.replace(Regex("<(script|style)\\b[^>]*>(?:[\\s\\S]*?</\\1\\s*>|[\\s\\S]*$)", RegexOption.IGNORE_CASE), "")
        .replace(Regex("<!--[\\s\\S]*?-->"), "")
    var count = 0
    for (token in Regex("<[^>]+>|[^<]+").findAll(sanitized)) {
        if (++count > 60_000) fail(PocketError.PROTOCOL)
        val raw = token.value
        if (!raw.startsWith('<')) stack.last().parts.add(entities(raw))
        else if (raw.startsWith("</")) {
            val tag = raw.removePrefix("</").substringBefore('>').trim().lowercase()
            val index = stack.indexOfLast { it.tag == tag }
            if (index > 0) while (stack.size > index) stack.removeAt(stack.lastIndex)
        } else if (!raw.startsWith("<!") && !raw.startsWith("<?")) {
            val tag = Regex("^<([A-Za-z0-9]+)").find(raw)?.groupValues?.get(1)?.lowercase() ?: continue
            val attrs = Regex("([A-Za-z_:][A-Za-z0-9_:.-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))").findAll(raw).associate {
                it.groupValues[1].lowercase() to entities(it.groupValues.drop(2).firstOrNull(String::isNotEmpty).orEmpty())
            }
            val node = Node(tag, attrs); stack.last().parts.add(node)
            if (tag !in setOf("input", "img", "br", "hr", "meta", "link", "area", "base", "wbr", "source", "embed") && !raw.endsWith("/>")) {
                if (stack.size >= 128) fail(PocketError.PROTOCOL)
                stack.add(node)
            }
        }
    }
    return root
}

private class Node(val tag: String, val attrs: Map<String, String> = emptyMap()) {
    val parts = mutableListOf<Any>()
    val classes get() = attrs["class"].orEmpty().split(Regex("\\s+")).toSet()
    fun walk(): Sequence<Node> = sequence { parts.filterIsInstance<Node>().forEach { yield(it); yieldAll(it.walk()) } }
    fun findClass(name: String) = walk().firstOrNull { name in it.classes }
    fun text(): String = clean(parts.joinToString("") { if (it is Node) it.text() + if (it.tag in setOf("div", "p", "li", "br", "tr")) "\n" else "" else it.toString() })
}

private fun entities(value: String): String = Regex("&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos|nbsp);").replace(value) {
    when (val v = it.groupValues[1]) {
        "amp" -> "&"; "lt" -> "<"; "gt" -> ">"; "quot" -> "\""; "apos" -> "'"; "nbsp" -> " "
        else -> {
            val point = (if (v.startsWith("#x")) v.drop(2).toIntOrNull(16) else v.drop(1).toIntOrNull())
            when {
                point == null || point !in 1..0x10ffff || point in 0xd800..0xdfff -> ""
                point <= 0xffff -> point.toChar().toString()
                else -> { val n = point - 0x10000; "${(0xd800 + (n shr 10)).toChar()}${(0xdc00 + (n and 0x3ff)).toChar()}" }
            }
        }
    }
}
private fun clean(value: String): String = value.replace(Regex("(?:联系人|联系电话)\\s*[：:][^\\n]*"), "")
    .replace(Regex("(?<![0-9])(?:1[3-9][0-9]{9}|0[0-9]{2,3}[- ]?[0-9]{7,8})(?![0-9])"), "")
    .replace(Regex("[ \\t\\r]+"), " ").replace(Regex("\\n\\s*\\n+"), "\n").trim()
