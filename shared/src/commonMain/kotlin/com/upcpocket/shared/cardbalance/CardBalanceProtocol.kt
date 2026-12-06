package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.StudentIdFormat
import io.ktor.http.Parameters
import io.ktor.http.parameters
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

internal object CardBalanceProtocol {
    const val ENDPOINT = "http://jhzf.upc.edu.cn:20081/wechat/callinterface/getCardInfo.html"
    private val AMOUNT_REGEX = Regex("-?[0-9]{1,15}")

    fun form(studentId: String): Parameters {
        if (!StudentIdFormat.isValid(studentId)) fail(PocketError.INVALID_INPUT)
        return parameters {
            append("sno", studentId)
            append("xxbh", "synjones")
            append("idtype", "sno")
            append("id", studentId)
        }
    }

    fun parse(
        body: String,
        accountVersion: String,
        expectedStudentId: String,
        fetchedAtEpochMillis: Long,
    ): CardBalanceSnapshot {
        if (accountVersion.isBlank() || !StudentIdFormat.isValid(expectedStudentId) || fetchedAtEpochMillis <= 0L) {
            fail(PocketError.PROTOCOL)
        }
        val root = runCatching { Json.parseToJsonElement(body) as? JsonObject }.getOrNull()
            ?: fail(PocketError.PROTOCOL)
        if ((root["retcode"] as? JsonPrimitive)?.content != "0") fail(PocketError.PROTOCOL)
        val cards = root["card"] as? JsonArray ?: fail(PocketError.PROTOCOL)
        if (cards.size != 1) fail(PocketError.PROTOCOL)
        val card = cards.single() as? JsonObject ?: fail(PocketError.PROTOCOL)
        if ((card["sno"] as? JsonPrimitive)?.content != expectedStudentId) fail(PocketError.PROTOCOL)
        val balanceCents = cents(card, "db_balance")
        val transitionCents = cents(card, "unsettle_amount")
        return CardBalanceSnapshot(
            accountVersion = accountVersion,
            studentId = expectedStudentId,
            balanceCents = balanceCents,
            transitionCents = transitionCents,
            fetchedAtEpochMillis = fetchedAtEpochMillis,
        )
    }

    private fun cents(card: JsonObject, key: String): Long {
        val raw = (card[key] as? JsonPrimitive)?.content ?: fail(PocketError.PROTOCOL)
        if (!AMOUNT_REGEX.matches(raw)) fail(PocketError.PROTOCOL)
        return raw.toLongOrNull() ?: fail(PocketError.PROTOCOL)
    }
}
