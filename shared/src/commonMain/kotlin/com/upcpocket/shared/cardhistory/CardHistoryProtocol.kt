// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*

internal object CardHistoryProtocol {
    private val identityKeys = setOf("sno", "username", "userName", "studentId", "studentNo")

    /** Fixed Android StudentIdFormat: all ASCII digits or the documented uppercase prefixes. */
    private fun validStudentId(value: String): Boolean {
        fun digits(start: Int) = (start until value.length).all { value[it] in '0'..'9' }
        return when {
            value.length in 8..16 && digits(0) -> true
            value.length == 9 && value[0] in listOf('S', 'Z', 'M') -> digits(1)
            value.length == 10 && value.startsWith("BZ") -> digits(2)
            value.length == 11 && value.startsWith("TS") -> digits(2)
            value.length == 12 && value.startsWith("BY") -> digits(2)
            else -> false
        }
    }

    private fun data(body: String, requireUniqueKeys: Boolean = false): JsonObject {
        if (body.length > 2 * 1024 * 1024) fail(PocketError.RESPONSE_TOO_LARGE)
        val root = try { Json.parseToJsonElement(body) as? JsonObject } catch (_: SerializationException) { null }
            ?: fail(PocketError.PROTOCOL)
        if (requireUniqueKeys && !hasUniqueObjectKeys(body)) fail(PocketError.PROTOCOL)
        val code = (root["code"] as? JsonPrimitive)?.intOrNull ?: fail(PocketError.PROTOCOL)
        if (code == 401 || code == 403) fail(PocketError.AUTH_REQUIRED)
        if (code != 200) fail(PocketError.UPSTREAM)
        return root["data"] as? JsonObject ?: fail(PocketError.PROTOCOL)
    }

    fun requireIdentity(body: String, username: String) {
        if (!validStudentId(username)) fail(PocketError.INVALID_INPUT)
        val root = data(body, requireUniqueKeys = true)
        val ids = mutableListOf<String>()
        fun visit(value: JsonElement, depth: Int) {
            if (depth > 3) fail(PocketError.PROTOCOL)
            when (value) {
                is JsonObject -> for ((key, item) in value) {
                    if (key in identityKeys) {
                        val id = (item as? JsonPrimitive)?.takeUnless { it is JsonNull }?.content ?: fail(PocketError.PROTOCOL)
                        if (!validStudentId(id)) fail(PocketError.PROTOCOL)
                        ids += id
                    } else if (item is JsonObject || item is JsonArray) visit(item, depth + 1)
                }
                is JsonArray -> value.forEach { if (it is JsonObject || it is JsonArray) visit(it, depth + 1) }
                else -> Unit
            }
        }
        visit(root, 0)
        if (ids.isEmpty() || ids.any { it != username }) fail(PocketError.AUTH_REQUIRED)
    }

    /** Syntax is already validated by Json; this pass only tracks scopes and decoded object keys. */
    private fun hasUniqueObjectKeys(body: String): Boolean {
        // A null entry represents an array; each object has its own independent key set.
        val scopes = mutableListOf<MutableSet<String>?>()
        var index = 0
        while (index < body.length) {
            when (body[index]) {
                '{' -> { if (scopes.size >= 64) return false; scopes.add(mutableSetOf()); index++ }
                '[' -> { if (scopes.size >= 64) return false; scopes.add(null); index++ }
                '}', ']' -> { if (scopes.isEmpty()) return false; scopes.removeAt(scopes.lastIndex); index++ }
                '"' -> {
                    val start = index++
                    while (index < body.length && body[index] != '"') {
                        if (body[index] == '\\') index++
                        index++
                    }
                    if (index >= body.length) return false
                    index++
                    var next = index
                    while (next < body.length && body[next].isWhitespace()) next++
                    if (next < body.length && body[next] == ':') {
                        val keys = scopes.lastOrNull() ?: return false
                        val key = try { (Json.parseToJsonElement(body.substring(start, index)) as? JsonPrimitive)?.content }
                            catch (_: SerializationException) { null } ?: return false
                        if (!keys.add(key)) return false
                    }
                }
                else -> index++
            }
        }
        return scopes.isEmpty()
    }

    private fun amountFen(element: JsonElement?): Long {
        val value = (element as? JsonPrimitive)?.takeUnless { it is JsonNull }?.content?.trim() ?: fail(PocketError.PROTOCOL)
        if (!value.matches(Regex("[0-9]+(?:\\.0+)?"))) fail(PocketError.PROTOCOL)
        return value.substringBefore('.').toLongOrNull() ?: fail(PocketError.PROTOCOL)
    }

    fun parseFirstPage(body: String): CardHistoryPage {
        val data = data(body)
        val records = data["records"] as? JsonArray ?: fail(PocketError.PROTOCOL)
        fun number(name: String): Int = (data[name] as? JsonPrimitive)?.intOrNull?.takeIf { it >= 0 } ?: fail(PocketError.PROTOCOL)
        val total = number("total")
        val pages = number("pages")
        if (records.size > total || (records.isNotEmpty() && pages == 0)) fail(PocketError.PROTOCOL)
        val rows = records.map { value ->
            val row = value as? JsonObject ?: fail(PocketError.PROTOCOL)
            fun field(key: String): String {
                val item = row[key] ?: return ""
                if (item is JsonNull) return ""
                return (item as? JsonPrimitive)?.content?.trim() ?: fail(PocketError.PROTOCOL)
            }
            val amount = amountFen(row["tranamt"])
            val category = when ((row["typeFrom"] as? JsonPrimitive)?.content) {
                "1" -> "收入"
                "2" -> "支出"
                else -> fail(PocketError.PROTOCOL)
            }
            val id = field("orderId").takeIf { it.isNotEmpty() && it.length <= 256 } ?: fail(PocketError.PROTOCOL)
            val time = field("jndatetimeStr").ifEmpty { field("effectdateStr") }.takeIf { it.isNotEmpty() && it.length <= 256 } ?: fail(PocketError.PROTOCOL)
            val title = field("resume").ifEmpty { "校园卡交易" }.takeIf { it.length <= 512 } ?: fail(PocketError.PROTOCOL)
            CardHistoryRow(id, title, time, category, if (category == "收入") amount else -amount)
        }
        if (rows.map { it.id }.distinct().size != rows.size) fail(PocketError.PROTOCOL)
        return CardHistoryPage(rows, total, pages, pages > 1)
    }
}
