package com.upcpocket.shared.campusmap

import com.upcpocket.core.campus.FloorPlanRoomNumbers

/** UTF-16 offsets into the host-normalized string. */
object FloorPlanRoomNumberBridge {
    fun matchOffsets(normalized: String): List<Int> = FloorPlanRoomNumbers.matchOffsets(normalized)
}
