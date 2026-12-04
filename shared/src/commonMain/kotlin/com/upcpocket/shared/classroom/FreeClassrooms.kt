package com.upcpocket.shared.classroom

import com.upcpocket.core.classroom.ClassroomCampus
import com.upcpocket.core.classroom.ClassroomCompatibility
import com.upcpocket.core.classroom.ClassroomProtocol
import com.upcpocket.core.classroom.ClassroomProtocolException
import com.upcpocket.core.classroom.ClassroomQuery
import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.protocolError
import com.upcpocket.shared.network.schoolData
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.pocketResult
import io.ktor.http.parameters
import kotlin.time.Clock

enum class Campus(val schoolLabel: String) {
    TANGDAOWAN("唐岛湾校区"),
    GUZHENKOU("古镇口校区"),
}

class FreeClassroomQuery(
    val campus: Campus,
    val date: String,
    val building: String,
    val periods: List<Int>,
)

class Classroom internal constructor(
    val code: String,
    val name: String,
    val building: String,
    val capacity: Int?,
    val available: Boolean,
)

class FreeClassroomResult internal constructor(
    val query: FreeClassroomQuery,
    val buildings: List<String>,
    val rooms: List<Classroom>,
    val fetchedAtEpochMillis: Long,
) {
    val availableRooms: List<Classroom> get() = rooms.filter(Classroom::available)
}

class FreeClassroomRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    suspend fun query(query: FreeClassroomQuery): PocketResult<FreeClassroomResult> = pocketResult {
        val date = schoolDate(query.date)?.toString() ?: fail(PocketError.INVALID_INPUT)
        val building = query.building.trim()
        val periods = query.periods.distinct().sorted()
        if (building.isEmpty() || building.length > 100 || building.any(Char::isISOControl) ||
            periods.isEmpty() || periods.any { it !in 1..13 }
        ) fail(PocketError.INVALID_INPUT)

        val campus = when (query.campus) {
            Campus.TANGDAOWAN -> ClassroomCampus.TANGDAOWAN
            Campus.GUZHENKOU -> ClassroomCampus.GUZHENKOU
        }
        val classroomQuery = ClassroomQuery(campus, date, building, periods)
        val form = parameters {
            ClassroomProtocol.formFields(classroomQuery).forEach { (key, value) -> append(key, value) }
        }
        val normalizedQuery = FreeClassroomQuery(query.campus, date, building, periods)
        val data = http.request(SchoolEndpoint.FREE_CLASSROOM, form).document.schoolData(authenticated = false)
        val fetchedAt = clock.now().toEpochMilliseconds()
        val parsed = try {
            ClassroomProtocol.parseData(data, classroomQuery, ClassroomCompatibility.IOS)
        } catch (_: ClassroomProtocolException) {
            protocolError()
        }
        val rooms = parsed.rooms.map { room ->
            Classroom(room.code, room.name, room.building, room.capacity, room.available)
        }
        FreeClassroomResult(normalizedQuery, parsed.buildings, rooms, fetchedAt)
    }

    companion object {
        const val ALL_BUILDINGS = "全部"
    }
}
