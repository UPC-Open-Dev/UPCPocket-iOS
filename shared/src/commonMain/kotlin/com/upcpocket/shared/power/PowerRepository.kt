package com.upcpocket.shared.power

import com.upcpocket.shared.*
import com.upcpocket.shared.network.StudentIdFormat
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlin.time.Clock

@Serializable
class PowerRecord internal constructor(
    val building: String,
    val room: String,
    val kwh: String,
    val recordedAtEpochMillis: Long,
    val source: String = "manual",
) {
    val isManual: Boolean get() = source != "query"
}

internal interface PowerStore {
    suspend fun read(): PowerRecord?
    suspend fun write(record: PowerRecord)
    suspend fun clear()
}
internal expect fun platformPowerRepository(): PowerRepository

class PowerRepository internal constructor(
    private val store: PowerStore,
    private val clock: Clock,
    private val client: TangdaowanPowerClient? = null,
) {
    private val lock = Mutex()
    private var generation = 0

    suspend fun cached(): PocketResult<PowerRecord> = lock.withLock {
        pocketResult { store.read()?.also { if (!valid(it)) fail(PocketError.STORAGE) } ?: fail(PocketError.CACHE_MISSING) }
    }

    suspend fun save(building: String, room: String, kwh: String): PocketResult<PowerRecord> = lock.withLock {
        pocketResult {
            generation++
            val record = PowerRecord(building.trim(), room.trim(), kwh.trim(), clock.now().toEpochMilliseconds(), source = "manual")
            if (!valid(record)) fail(PocketError.INVALID_INPUT)
            store.write(record)
            record
        }
    }

    suspend fun fetchBuildings(): PocketResult<List<String>> = pocketResult {
        (client ?: fail(PocketError.UPSTREAM)).fetchBuildings()
    }

    suspend fun queryTangdaowan(building: String, room: String): PocketResult<ElectricityQueryResult> = pocketResult {
        val cleanBuilding = building.trim()
        val cleanRoom = room.trim()
        if (!validText(cleanBuilding) || !validText(cleanRoom)) fail(PocketError.INVALID_INPUT)
        val activeClient = client ?: fail(PocketError.UPSTREAM)
        val startGeneration = lock.withLock { generation }
        val result = activeClient.query(cleanBuilding, cleanRoom)
        val reading = result.reading ?: return@pocketResult result
        val resolvedBuilding = reading.building.ifBlank { cleanBuilding }
        val resolvedRoom = reading.room.ifBlank { cleanRoom }
        if (resolvedBuilding != cleanBuilding || resolvedRoom != cleanRoom) {
            return@pocketResult ElectricityQueryResult(
                reading = null,
                candidates = listOf(ElectricityCandidate(reading.systemNo, resolvedBuilding, resolvedRoom)),
            )
        }
        val record = PowerRecord(
            building = cleanBuilding,
            room = cleanRoom,
            kwh = reading.kwh,
            recordedAtEpochMillis = clock.now().toEpochMilliseconds(),
            source = "query",
        )
        if (!valid(record)) fail(PocketError.PROTOCOL)
        lock.withLock {
            if (generation != startGeneration) fail(PocketError.SUPERSEDED)
            store.write(record)
        }
        ElectricityQueryResult(
            reading = ElectricityReading(cleanBuilding, cleanRoom, reading.systemNo, reading.kwh),
            candidates = emptyList(),
        )
    }

    fun guzhenkouUrl(studentId: String): String? {
        val allowed = studentId.isNotEmpty() &&
            studentId.all { it in '0'..'9' || it in 'a'..'z' || it in 'A'..'Z' } &&
            StudentIdFormat.isValid(studentId.uppercase())
        return if (allowed) "http://shny.upc.edu.cn/ydd/sydxPay/payMobile?openId=$studentId" else null
    }

    suspend fun clear(): PocketResult<Boolean> = lock.withLock {
        pocketResult {
            generation++
            store.clear()
            true
        }
    }

    /** Local estimate only: amount in yuan divided by yuan per kWh, rounded half up. */
    fun estimate(amount: String, unitPrice: String): PocketResult<String> = pocketResult {
        val cents = fixed(amount.trim(), 2) ?: fail(PocketError.INVALID_INPUT)
        val price = fixed(unitPrice.trim(), 4) ?: fail(PocketError.INVALID_INPUT)
        if (price == 0L) fail(PocketError.INVALID_INPUT)
        val numerator = cents * 10_000L
        val hundredths = (numerator + price / 2) / price
        "${hundredths / 100}.${(hundredths % 100).toString().padStart(2, '0')}"
    }

    private fun fixed(value: String, scale: Int): Long? {
        if (!Regex("(?:0|[1-9][0-9]{0,6})(?:\\.[0-9]{1,$scale})?").matches(value)) return null
        val parts = value.split('.')
        val fraction = parts.getOrElse(1) { "" }.padEnd(scale, '0')
        return parts[0].toLong() * (if (scale == 2) 100 else 10_000) + fraction.toLong()
    }

    private fun valid(r: PowerRecord): Boolean {
        if (!validText(r.building) || !validText(r.room) || r.recordedAtEpochMillis <= 0) return false
        return when (r.source) {
            "query" -> ElectricityProtocol.QUERIED_KWH.matches(r.kwh)
            "manual" -> number.matches(r.kwh)
            else -> false
        }
    }

    private fun validText(s: String) = s.isNotBlank() && s.length <= 80 && s.none(Char::isISOControl)

    private companion object {
        val number = Regex("(?:0|[1-9][0-9]{0,6})(?:\\.[0-9]{1,3})?")
    }
}
