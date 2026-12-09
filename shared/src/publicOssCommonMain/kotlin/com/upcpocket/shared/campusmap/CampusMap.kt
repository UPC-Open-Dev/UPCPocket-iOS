package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult

class CampusMap private constructor(val campuses: List<MapCampus>) {
    fun search(campus: String, query: String): List<MapPlace> = emptyList()

    fun resolvePlace(campus: String, placeId: String): MapPlace? = null

    fun resolveTimetablePlace(raw: String): CampusPlaceMatch? = null

    fun insideCampus(campus: String, point: MapPoint): Boolean = false

    fun isInsideBuilding(campus: String, point: MapPoint): Boolean = false

    fun routePlaces(campus: String, startPlaceId: String?, startPoint: MapPoint?, endPlaceId: String, bike: Boolean): PocketResult<MapRoute> =
        closedSourceResult()

    fun routePlacesWithPreference(
        campus: String,
        startPlaceId: String?,
        startPoint: MapPoint?,
        endPlaceId: String,
        bike: Boolean,
        preferredEntranceId: String? = null,
    ): PocketResult<MapRoute> = closedSourceResult()

    fun route(campus: String, start: MapPoint, end: MapPoint, bike: Boolean): PocketResult<MapRoute> =
        closedSourceResult()

    companion object {
        fun parse(raw: String): PocketResult<CampusMap> = closedSourceResult()
    }
}
