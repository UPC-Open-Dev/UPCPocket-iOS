package com.upcpocket.shared.classroom

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult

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

class FreeClassroomRepository internal constructor() {
    suspend fun query(query: FreeClassroomQuery): PocketResult<FreeClassroomResult> = closedSourceResult()

    suspend fun schedule(roomCode: String, date: String): PocketResult<ClassroomSchedule> = closedSourceResult()

    companion object {
        const val ALL_BUILDINGS = "全部"
    }
}
