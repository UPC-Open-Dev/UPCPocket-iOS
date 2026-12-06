package com.upcpocket.shared.campusmap

import com.upcpocket.core.campus.CampusDistance
import com.upcpocket.core.campus.CampusPlaceNames
import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.pocketResult
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlin.math.PI
import kotlin.math.cos

@Serializable data class MapPoint(val lon: Double, val lat: Double)
@Serializable data class MapShape(val kind: String, val points: List<List<Double>>) {
    val displayPoints: List<MapPoint> get() = points.map(::point)
}
@Serializable data class MapPlace(
    val id: String, val name: String, val kind: String, val aliases: List<String>,
    val point: List<Double>? = null, val confidence: String, val parentId: String? = null,
    val region: String? = null, val accessPoint: List<Double>? = null,
) {
    val displayPoint: MapPoint? get() = point?.let(::point)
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
@Serializable private data class Catalog(val version: Int, val campuses: List<MapCampus>)
data class CampusPlaceMatch(val campusId: String, val place: MapPlace)
data class MapRoute(
    val points: List<MapPoint>, val meters: Double, val seconds: Double,
    val bikeFromIndex: Int, val walkFromIndex: Int,
    val destinationEntrance: String? = null,
    val destinationEntranceId: String? = null,
    val startFromEntrance: Boolean = false,
)

class CampusMap private constructor(val campuses: List<MapCampus>) {
    fun search(campus: String, query: String): List<MapPlace> {
        val data = campuses.firstOrNull { it.id == campus } ?: return emptyList()
        val key = CampusPlaceNames.searchKey(query)
        if (key.isEmpty()) return emptyList()
        return data.places.mapNotNull { place ->
            if (place.point == null || place.isEntrance) return@mapNotNull null
            val keys = (listOf(place.name, place.kind, place.region.orEmpty()) + place.aliases)
                .map(CampusPlaceNames::searchKey)
            val rank = when {
                keys.first() == key -> 0
                key in keys -> 1
                keys.any { it.startsWith(key) } -> 2
                keys.any { it.contains(key) } -> 3
                else -> return@mapNotNull null
            }
            rank to place
        }.sortedBy { it.first }.map { it.second }
    }

    fun resolvePlace(campus: String, placeId: String): MapPlace? {
        val data = campuses.firstOrNull { it.id == campus } ?: return null
        return data.places.firstOrNull { place ->
            place.id == placeId && place.point != null && place.hasMappedPosition && !place.isEntrance
        }
    }

    fun resolveTimetablePlace(raw: String): CampusPlaceMatch? {
        fun key(text: String): String = CampusPlaceNames.searchKey(normalizeFullwidth(text))

        val value = normalizeFullwidth(raw).trim()
        val query = key(value)
        if (query.isEmpty()) return null
        val sites = campuses.flatMap { campus ->
            campus.places.filter { !it.isEntrance && it.point != null && it.hasMappedPosition }.map { campus to it }
        }

        fun exactMatches(term: String): List<Pair<MapCampus, MapPlace>> =
            sites.filter { (_, place) -> key(place.name) == term }.ifEmpty {
                sites.filter { (_, place) -> term.length >= 2 && place.aliases.any { key(it) == term } }
            }

        fun roomMatches(term: String): List<Pair<MapCampus, MapPlace>> {
            val matches = sites.mapNotNull { site ->
                val place = site.second
                val prefixLength = (listOf(place.name) + place.aliases)
                    .map(::key)
                    .filter { it.isNotEmpty() && term.startsWith(it) && roomNumber.matches(term.substring(it.length)) }
                    .maxOfOrNull(String::length)
                prefixLength?.let { it to site }
            }
            val longestPrefix = matches.maxOfOrNull { it.first } ?: return emptyList()
            return matches.filter { it.first == longestPrefix }.map { it.second }
        }

        val direct = exactMatches(query).ifEmpty { roomMatches(query) }
        if (direct.isNotEmpty()) {
            return direct.singleOrNull()?.let { CampusPlaceMatch(it.first.id, it.second) }
        }

        var candidate = value
        val notes = mutableListOf<String>()
        while (true) {
            val note = trailingPlaceNote.find(candidate) ?: return null
            notes.add(note.groupValues[1])
            candidate = candidate.substring(0, note.range.first).trimEnd()
            if (candidate.count { it == '(' } != candidate.count { it == ')' }) return null

            val matches = roomMatches(key(candidate))
            if (matches.isEmpty()) continue
            val match = matches.singleOrNull() ?: return null
            val valid = notes.all { annotation ->
                val term = key(annotation)
                val campusNames = campuses.filter { it.name in term }
                val unknownCampus = campusNames.isEmpty() && listOf("校区", "东营", "科教园区").any { it in term }
                val region = listOf("东区", "西区").filter { it == term || campusNames.isNotEmpty() && it in term }
                !unknownCampus && campusNames.all { it.id == match.first.id } &&
                    region.all { it == match.second.region } &&
                    exactMatches(term).ifEmpty { roomMatches(term) }.all {
                        it.first.id == match.first.id && it.second.id == match.second.id
                    }
            }
            return if (valid) CampusPlaceMatch(match.first.id, match.second) else null
        }
    }

    fun insideCampus(campus: String, point: MapPoint): Boolean {
        val data = campuses.firstOrNull { it.id == campus } ?: return false
        return inside(data, point)
    }

    fun isInsideBuilding(campus: String, point: MapPoint): Boolean {
        val data = campuses.firstOrNull { it.id == campus } ?: return false
        return inBuilding(data, point)
    }

    /** Place IDs are resolved here, including parent buildings and surveyed entrances. */
    fun routePlaces(campus: String, startPlaceId: String?, startPoint: MapPoint?, endPlaceId: String, bike: Boolean): PocketResult<MapRoute> =
        routePlacesWithPreference(campus, startPlaceId, startPoint, endPlaceId, bike, preferredEntranceId = null)

    fun routePlacesWithPreference(
        campus: String,
        startPlaceId: String?,
        startPoint: MapPoint?,
        endPlaceId: String,
        bike: Boolean,
        preferredEntranceId: String? = null,
    ): PocketResult<MapRoute> = pocketResult {
        val data = campus(campus)
        if ((startPlaceId == null) == (startPoint == null)) fail(PocketError.INVALID_INPUT)
        val starts = if (startPoint != null) listOf(Target(startPoint, snapLimit = 50.0)) else targets(data, startPlaceId!!)
        val ends = targets(data, endPlaceId)
        val preferredEnds = preferredEntranceId?.let { id -> ends.filter { it.entranceId == id } }.orEmpty()
        if (preferredEnds.isNotEmpty() && preferredEnds.size < ends.size) {
            try {
                plan(data, starts, preferredEnds, bike, indoorOrigin = startPoint)
            } catch (failure: PocketFailure) {
                if (failure.error == PocketError.CACHE_MISSING) {
                    plan(data, starts, ends, bike, indoorOrigin = startPoint)
                } else {
                    throw failure
                }
            }
        } else {
            plan(data, starts, ends, bike, indoorOrigin = startPoint)
        }
    }

    fun route(campus: String, start: MapPoint, end: MapPoint, bike: Boolean): PocketResult<MapRoute> = pocketResult {
        plan(campus(campus), listOf(Target(start, snapLimit = 50.0)), listOf(Target(end)), bike, indoorOrigin = null)
    }

    private fun campus(id: String) = campuses.firstOrNull { it.id == id } ?: fail(PocketError.INVALID_INPUT)

    companion object {
        private val format = Json { ignoreUnknownKeys = true }

        fun parse(raw: String): PocketResult<CampusMap> = try {
            val data = format.decodeFromString<Catalog>(raw)
            require(data.version == 1 && data.campuses.map { it.id }.toSet() == setOf("tdw", "gzk") && data.campuses.size == 2)
            data.campuses.forEach { c ->
                require(c.bounds.size == 4 && c.bounds[0] < c.bounds[2] && c.bounds[1] < c.bounds[3])
                require(c.areas.isNotEmpty() && c.areas.all { it.size >= 3 && it.all(::validPoint) })
                require(c.geometry.all { shape -> shape.points.all(::validPoint) })
                require(c.places.map { it.id }.distinct().size == c.places.size)
                require(c.places.all { (it.point == null || validPoint(it.point)) && (it.accessPoint == null || validPoint(it.accessPoint)) })
                val ids = c.network.nodes.map { it.id }
                require(ids.distinct().size == ids.size && c.network.nodes.all { validPoint(it.point) })
                val set = ids.toSet()
                require(c.network.edges.all { it.from in set && it.to in set })
            }
            pocketResult { CampusMap(data.campuses) }
        } catch (_: IllegalArgumentException) { pocketResult { fail(PocketError.PROTOCOL) } }
    }
}

private data class Target(
    val point: MapPoint,
    val door: MapPoint? = null,
    val entranceName: String? = null,
    val entranceId: String? = null,
    val snapLimit: Double = 65.0,
)

private fun connectedEntrances(campus: MapCampus, place: MapPlace): List<MapPlace> {
    val host = place.parentId ?: place.id
    val candidates = if (place.isEntrance) listOf(place) else campus.places.filter { it.parentId == host }
    return candidates.filter { entry ->
        val door = entry.point?.let(::point) ?: return@filter false
        val access = entry.accessPoint?.let(::point) ?: return@filter false
        entry.isEntrance && entry.confidence == "surveyed" &&
            inside(campus, door) && inside(campus, access) &&
            (campus.id != "tdw" || !inBuilding(campus, door))
    }
}

private fun originEntrances(campus: MapCampus, from: MapPoint): List<MapPlace> {
    if (campus.id != "tdw") return emptyList()
    val footprint = campus.geometry.singleOrNull { shape ->
        shape.kind == "building" && shape.points.size >= 3 && contains(shape.points, from, edgeTolerance = 0.05)
    } ?: return emptyList()
    val host = campus.places.singleOrNull { place ->
        !place.isEntrance && place.parentId == null && place.hasMappedPosition &&
            place.point?.let { contains(footprint.points, point(it), edgeTolerance = 0.05) } == true
    } ?: return emptyList()
    return connectedEntrances(campus, host).filter { entrance ->
        entrance.accessPoint?.let { !inBuilding(campus, point(it)) } == true
    }
}

private fun targets(campus: MapCampus, id: String): List<Target> {
    val place = campus.places.firstOrNull { it.id == id } ?: fail(PocketError.INVALID_INPUT)
    val host = place.parentId ?: place.id
    val entrances = connectedEntrances(campus, place).mapNotNull { entry ->
        val door = entry.point?.let(::point) ?: return@mapNotNull null
        val access = entry.accessPoint?.let(::point) ?: return@mapNotNull null
        Target(access, door, entry.name, entry.id, snapLimit = 1.0)
    }
    if (entrances.isNotEmpty() || place.isEntrance) return entrances
    val building = campus.places.firstOrNull { it.id == host } ?: return emptyList()
    return if (building.hasMappedPosition) {
        building.point?.let { listOf(Target(point(it))) } ?: emptyList()
    } else emptyList()
}

private data class Segment(val a: Int, val b: Int)
private data class Snap(val segment: Segment, val point: MapPoint, val fraction: Double)
private data class VertexSnap(val vertex: Int, val snap: Snap, val target: Target)
private data class Arc(val to: Int, val seconds: Double)
private enum class TravelState { BEFORE_CYCLING, CYCLING, WALKING }

private fun plan(
    campus: MapCampus,
    starts: List<Target>,
    ends: List<Target>,
    bike: Boolean,
    indoorOrigin: MapPoint? = null,
): MapRoute {
    if (starts.isEmpty() || ends.isEmpty()) fail(PocketError.CACHE_MISSING)
    if (starts.none { inside(campus, it.point) } || ends.none { inside(campus, it.point) }) fail(PocketError.INVALID_INPUT)
    val points = campus.network.nodes.map { point(it.point) }.toMutableList()
    val indexes = campus.network.nodes.mapIndexed { index, node -> node.id to index }.toMap()
    val indexed = campus.network.edges.map { Triple(indexes.getValue(it.from), indexes.getValue(it.to), it) }
    fun segment(a: Int, b: Int) = Segment(minOf(a, b), maxOf(a, b))
    val segments = indexed.filter { it.third.walk || (bike && it.third.bike) }
        .map { segment(it.first, it.second) }.distinct()
    fun snap(target: Target): Snap? {
        if (!inside(campus, target.point)) return null
        return segments.mapNotNull { edge ->
            val a = points[edge.a]; val b = points[edge.b]
            val scale = cos((a.lat + b.lat) * PI / 360)
            val dx = (b.lon - a.lon) * scale; val dy = b.lat - a.lat
            val length = dx * dx + dy * dy
            val t = if (length == 0.0) 0.0 else (((target.point.lon - a.lon) * scale * dx + (target.point.lat - a.lat) * dy) / length).coerceIn(0.0, 1.0)
            val projection = when (t) {
                0.0 -> a
                1.0 -> b
                else -> MapPoint(a.lon + (b.lon - a.lon) * t, a.lat + (b.lat - a.lat) * t)
            }
            val d = distance(projection, target.point)
            if (d > target.snapLimit || (campus.id == "tdw" && inBuilding(campus, projection))) null else d to Snap(edge, projection, t)
        }.minByOrNull { it.first }?.second
    }
    val snaps = mutableListOf<VertexSnap>()
    fun addTargets(targets: List<Target>): List<VertexSnap> = targets.mapNotNull { target ->
        val snapped = snap(target) ?: return@mapNotNull null
        val vertex = points.size
        points.add(snapped.point)
        VertexSnap(vertex, snapped, target).also(snaps::add)
    }
    val directOrigins = addTargets(starts)
    var usedIndoorEntrance = false
    val origins = if (directOrigins.isEmpty() && indoorOrigin != null) {
        val indoorTargets = originEntrances(campus, indoorOrigin).mapNotNull { entrance ->
            val access = entrance.accessPoint?.let(::point) ?: return@mapNotNull null
            val snapped = snap(Target(access, entrance.point?.let(::point), entrance.name, entrance.id, snapLimit = 1.0))
                ?: return@mapNotNull null
            Triple(entrance, access, snapped)
        }.minByOrNull { (entrance, _, _) ->
            distance(indoorOrigin, point(entrance.point!!))
        }
        if (indoorTargets != null) {
            usedIndoorEntrance = true
            val (entrance, access, snapped) = indoorTargets
            val vertex = points.size
            points.add(snapped.point)
            val target = Target(access, entrance.point?.let(::point), entrance.name, entrance.id, snapLimit = 1.0)
            listOf(VertexSnap(vertex, snapped, target).also(snaps::add))
        } else {
            emptyList()
        }
    } else {
        directOrigins
    }
    val destinations = addTargets(ends)
    if (origins.isEmpty() || destinations.isEmpty()) fail(PocketError.CACHE_MISSING)
    val modeCount = TravelState.entries.size
    fun state(vertex: Int, mode: TravelState) = vertex * modeCount + mode.ordinal
    fun vertex(state: Int) = state / modeCount
    val beforeCycling = TravelState.BEFORE_CYCLING
    val cycling = TravelState.CYCLING
    val walking = TravelState.WALKING
    val source = points.size * modeCount
    val sink = source + 1
    val graph = Array(sink + 1) { mutableListOf<Arc>() }
    fun arc(from: Int, to: Int, seconds: Double) { graph[from].add(Arc(to, seconds)) }
    fun roadArc(from: Int, to: Int, seconds: Double) {
        arc(from, to, seconds)
        // A snap that falls on a junction shares that point with all incident roads.
        if (seconds == 0.0) arc(to, from, 0.0)
    }
    // Insert projected points only on their original edge; crossing segments never become junctions.
    val snapsBySegment = snaps.groupBy { it.snap.segment }
    indexed.forEach { (from, to, edge) ->
        val key = segment(from, to)
        val split = snapsBySegment[key].orEmpty().sortedBy { if (from == key.a) it.snap.fraction else 1 - it.snap.fraction }
        val vertices = listOf(from) + split.map { it.vertex } + to
        vertices.zipWithNext().forEach { (a, b) ->
            val d = distance(points[a], points[b])
            if (edge.walk) {
                roadArc(state(a, walking), state(b, walking), d / 1.35)
                if (bike) roadArc(state(a, beforeCycling), state(b, beforeCycling), d / 1.35)
            }
            if (bike && edge.bike) {
                roadArc(state(a, cycling), state(b, cycling), d / 3.6)
                if (d > 0.0) arc(state(a, beforeCycling), state(b, cycling), d / 3.6)
                else roadArc(state(a, beforeCycling), state(b, beforeCycling), 0.0)
            }
        }
    }
    if (bike) for (vertex in points.indices) arc(state(vertex, cycling), state(vertex, walking), 0.0)
    val initial = if (bike) beforeCycling else walking
    origins.forEach { arc(source, state(it.vertex, initial), 0.0) }
    destinations.forEach { end ->
        val tail = end.target.door?.let { distance(points[end.vertex], it) } ?: 0.0
        arc(state(end.vertex, walking), sink, tail / 1.35)
        if (bike && tail < 0.05) arc(state(end.vertex, cycling), sink, 0.0)
    }
    val costs = DoubleArray(graph.size) { Double.POSITIVE_INFINITY }
    val previous = IntArray(graph.size) { -1 }
    val visited = BooleanArray(graph.size)
    costs[source] = 0.0
    for (iteration in graph.indices) {
        var u = -1
        for (candidate in graph.indices) if (!visited[candidate] && (u < 0 || costs[candidate] < costs[u])) u = candidate
        if (u < 0 || !costs[u].isFinite() || u == sink) break
        visited[u] = true
        graph[u].forEach { edge ->
            val next = costs[u] + edge.seconds
            if (next < costs[edge.to]) { costs[edge.to] = next; previous[edge.to] = u }
        }
    }
    if (!costs[sink].isFinite()) fail(PocketError.CACHE_MISSING)
    val selected = previous[sink]
    val destination = destinations.first { it.vertex == vertex(selected) }
    val states = mutableListOf<Int>()
    var cursor = selected
    while (cursor != source && cursor >= 0) { states.add(cursor); cursor = previous[cursor] }
    states.reverse()
    val routePoints = mutableListOf<MapPoint>()
    var bikeFrom = -1
    var walkFrom = -1
    states.forEach { state ->
        val mode = TravelState.entries[state % modeCount]
        if (mode == cycling && bikeFrom < 0) bikeFrom = routePoints.lastIndex
        val p = points[vertex(state)]
        if (routePoints.lastOrNull()?.let { distance(it, p) >= 0.05 } != false) routePoints.add(p)
        if (bike && mode == walking && walkFrom < 0) walkFrom = routePoints.lastIndex
    }
    destination.target.door?.let { if (distance(routePoints.last(), it) >= 0.05) routePoints.add(it) }
    val meters = routePoints.zipWithNext().sumOf { (a, b) -> distance(a, b) }
    return MapRoute(
        points = routePoints,
        meters = meters,
        seconds = costs[sink],
        bikeFromIndex = bikeFrom,
        walkFromIndex = walkFrom,
        destinationEntrance = destination.target.entranceName,
        destinationEntranceId = destination.target.entranceId,
        startFromEntrance = usedIndoorEntrance,
    )
}

private val roomNumber = Regex("[a-z]?[0-9]{2,5}(?:教室|机房|室)?")
private val trailingPlaceNote = Regex("\\(([^()]+)\\)\\s*$")

private fun normalizeFullwidth(text: String): String = buildString(text.length) {
    for (ch in text) {
        when (ch) {
            '\u3000' -> append(' ')
            in '\uFF01'..'\uFF5E' -> append((ch.code - 0xFEE0).toChar())
            else -> append(ch)
        }
    }
}

private fun validPoint(p: List<Double>) = p.size == 2 && p[0] in -180.0..180.0 && p[1] in -90.0..90.0
private fun point(p: List<Double>) = MapPoint(p[0], p[1])
private fun distance(a: MapPoint, b: MapPoint) = CampusDistance.meters(
    a.lon - b.lon, a.lat - b.lat, cos((a.lat + b.lat) * PI / 360), scaleBeforeHypot = false,
)

private fun pointToSegmentDistance(p: MapPoint, a: MapPoint, b: MapPoint): Double {
    val scale = cos((a.lat + b.lat) * PI / 360)
    val dx = (b.lon - a.lon) * scale
    val dy = b.lat - a.lat
    val len = dx * dx + dy * dy
    val t = if (len == 0.0) 0.0 else (((p.lon - a.lon) * scale * dx + (p.lat - a.lat) * dy) / len).coerceIn(0.0, 1.0)
    val proj = MapPoint(a.lon + (b.lon - a.lon) * t, a.lat + (b.lat - a.lat) * t)
    return distance(p, proj)
}

private fun contains(poly: List<List<Double>>, p: MapPoint, edgeTolerance: Double = 0.7): Boolean {
    var result = false
    var j = poly.lastIndex
    for (i in poly.indices) {
        val a = poly[i]; val b = poly[j]
        if (edgeTolerance > 0.0 && pointToSegmentDistance(p, point(a), point(b)) <= edgeTolerance) return true
        if ((a[1] > p.lat) != (b[1] > p.lat) && p.lon < (b[0] - a[0]) * (p.lat - a[1]) / (b[1] - a[1]) + a[0]) result = !result
        j = i
    }
    return result
}
private fun inside(campus: MapCampus, p: MapPoint) = campus.areas.any { contains(it, p, edgeTolerance = 0.7) }
private fun inBuilding(campus: MapCampus, p: MapPoint) = campus.geometry.any {
    it.kind == "building" && it.points.size >= 3 && contains(it.points, p, edgeTolerance = 0.05)
}
