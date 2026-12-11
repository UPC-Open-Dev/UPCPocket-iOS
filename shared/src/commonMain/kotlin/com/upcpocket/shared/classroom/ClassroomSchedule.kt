package com.upcpocket.shared.classroom

class ClassroomPeriodSlot internal constructor(val period: Int, val label: String?)

class ClassroomSchedule internal constructor(
    val roomCode: String,
    val date: String,
    val weekLabel: String?,
    val slots: List<ClassroomPeriodSlot>,
)
