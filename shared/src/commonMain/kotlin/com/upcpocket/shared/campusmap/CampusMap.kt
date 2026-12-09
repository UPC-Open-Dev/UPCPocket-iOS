package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import kotlinx.serialization.Serializable

@Serializable data class MapPoint(val lon: Double, val lat: Double)
@Serializable data class MapShape(val kind: String, val points: List<List<Double>>) {
    val displayPoints: List<MapPoint> get() = points.map { MapPoint(it[0], it[1]) }
}
@Serializable data class MapPlace(
    val id: String, val name: String, val kind: String, val aliases: List<String>,
    val point: List<Double>? = null, val confidence: String, val parentId: String? = null,
    val region: String? = null, val accessPoint: List<Double>? = null,
) {
    val displayPoint: MapPoint? get() = point?.let { MapPoint(it[0], it[1]) }
    val isEntrance: Boolean get() = kind == "entrance"
    val hasMappedPosition: Boolean get() = confidence in listOf("osm", "verified", "verified-area")
}
@Serializable data class MapNode(val id: String, val point: List<Double>)
@Serializable data class MapEdge(val from: String, val to: String, val walk: Boolean, val bike: Boolean)
@Serializable data class MapNetwork(val nodes: List<MapNode>, val edges: List<MapEdge>)
@Serializable data class MapCampus(
    val id: String, val name: String, val bounds: List<Double>, val areas: List<List<List<Double>>>,
    val geometry: List<MapShape>, val places: List<MapPlace>, val network: MapNetwork,
) {
    val west: Double get() = bounds[0]
    val south: Double get() = bounds[1]
    val east: Double get() = bounds[2]
    val north: Double get() = bounds[3]
}
data class CampusPlaceMatch(val campusId: String, val place: MapPlace)
data class MapRoute(
    val points: List<MapPoint>, val meters: Double, val seconds: Double,
    val bikeFromIndex: Int, val walkFromIndex: Int,
    val destinationEntrance: String? = null,
    val destinationEntranceId: String? = null,
    val startFromEntrance: Boolean = false,
)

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
