package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult

enum class EStationAccess { NATIVE_FORM, EXTERNAL, MINI_PROGRAM, FORM_UNKNOWN, GUIDE_ONLY, UNKNOWN }

enum class EStationMaterialsState { MISSING, EMPTY, AVAILABLE }

class EStationItem internal constructor(
    val rowKey: Int,
    internal val id: Long,
    val name: String,
    val department: String?,
    val access: EStationAccess,
    val idAmbiguous: Boolean,
)

class EStationPage internal constructor(
    val items: List<EStationItem>,
    val total: Int,
    val page: Int,
    val pageSize: Int,
    val hasMore: Boolean,
    val pageInRange: Boolean,
)

class EStationMaterial internal constructor(val label: String, val value: String, val truncated: Boolean)

class EStationGuide internal constructor(
    val title: String,
    val department: String?,
    val summaryText: String,
    val summaryTruncated: Boolean,
    val handlingPlace: String?,
    val handlingTimes: String?,
    val chargeType: String?,
    val charge: String?,
    val formCount: Int?,
    val startNodes: List<String>,
    val access: EStationAccess,
    val externalHost: String?,
    val materialsState: EStationMaterialsState,
    val materials: List<EStationMaterial>,
    val materialsTruncated: Boolean,
    val selectionMayBeAmbiguous: Boolean,
)

class EStationCatalog internal constructor(internal val items: List<EStationItem>) {
    fun search(keyword: String, page: Int): PocketResult<EStationPage> = closedSourceResult()
}

class EStationRepository internal constructor() {
    val officialPortalUrl: String get() = ""

    suspend fun loadCatalog(): PocketResult<EStationCatalog> = closedSourceResult()

    suspend fun loadGuide(catalog: EStationCatalog, rowKey: Int): PocketResult<EStationGuide> = closedSourceResult()
}
