package com.upcpocket.shared.power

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
