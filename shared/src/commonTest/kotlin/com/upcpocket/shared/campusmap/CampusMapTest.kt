package com.upcpocket.shared.campusmap

import com.upcpocket.shared.PocketError
import kotlin.test.*

class CampusMapTest {
    private val campus = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"p","name":"图书馆","kind":"building","aliases":["图书"],"point":[0.001,0.001],"confidence":"osm"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.0011,0.001]},{"id":"c","point":[0.0012,0.001]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"b","to":"c","walk":true,"bike":false}]}}"""
    private fun map() = CampusMap.parse("""{"version":1,"campuses":[${campus.replace("%s", "tdw")},${campus.replace("%s", "gzk")}]}""").value!!
    @Test fun searchAndInvalidData() {
        assertEquals("图书馆", map().search("tdw", "图书").single().name)
        assertEquals("图书馆", map().search("tdw", " 图·书（馆） ").single().name)
        assertTrue(map().search("tdw", " - () ").isEmpty())
        assertTrue(map().search("other", "图书").isEmpty())
        assertEquals(PocketError.PROTOCOL, CampusMap.parse("{}").error)
    }
    @Test fun directedRoadAndSingleBikeHandoff() {
        val map = map(); val a = MapPoint(0.001, 0.001); val c = MapPoint(0.0012, 0.001)
        val route = map.route("tdw", a, c, true).value!!
        val expected = kotlin.math.hypot(
            (a.lon - c.lon) * kotlin.math.cos((a.lat + c.lat) * kotlin.math.PI / 360), a.lat - c.lat,
        ) * 111195
        assertEquals(expected, route.meters, 1e-9)
        assertEquals(1, route.walkFromIndex)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", c, a, false).error)
        assertEquals(PocketError.INVALID_INPUT, map.route("tdw", MapPoint(2.0, 2.0), a, false).error)
    }

    @Test fun crossingRoadsWithoutSharedNodeStayDisconnected() {
        val graph = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[{"id":"a","point":[0.001,0.002]},{"id":"b","point":[0.003,0.002]},{"id":"c","point":[0.002,0.001]},{"id":"d","point":[0.002,0.003]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":false}]}}"""
        val map = CampusMap.parse("""{"version":1,"campuses":[${graph.replace("%s", "tdw")},${graph.replace("%s", "gzk")}]}""").value!!
        val start = MapPoint(0.0015, 0.002)
        val end = MapPoint(0.002, 0.0028)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", start, end, true).error)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", start, end, false).error)
    }

    @Test fun midEdgeProjectionPreservesDirection() {
        val map = map()
        val earlier = MapPoint(0.00102, 0.001)
        val later = MapPoint(0.00108, 0.001)
        assertNotNull(map.route("tdw", earlier, later, false).value)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", later, earlier, false).error)
    }

    @Test fun snapOnJunctionCanChooseAnotherOutgoingRoad() {
        val fork = campus.replace("[0.0012,0.001]", "[0.001,0.0012]")
            .replace("\"from\":\"b\",\"to\":\"c\"", "\"from\":\"a\",\"to\":\"c\"")
        val map = CampusMap.parse("""{"version":1,"campuses":[${fork.replace("%s", "tdw")},${fork.replace("%s", "gzk")}]}""").value!!
        val junction = MapPoint(0.001, 0.001)
        val destination = MapPoint(0.001, 0.0012)
        val route = assertNotNull(map.route("tdw", junction, destination, false).value)
        assertEquals(listOf(junction, destination), route.points)
        assertEquals(PocketError.CACHE_MISSING, map.route("tdw", destination, junction, false).error)
    }

    @Test fun choosesReachableSurveyedEntranceAndRejectsUntrustedPlace() {
        val graph = """{"id":"%s","name":"校区","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[{"id":"building","name":"教学楼","kind":"building","aliases":[],"point":[0.002,0.002],"confidence":"osm"},{"id":"untrusted","name":"待核地点","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"estimated"},{"id":"near","name":"断路入口","kind":"entrance","aliases":[],"point":[0.001,0.002],"accessPoint":[0.001,0.002],"parentId":"building","confidence":"surveyed"},{"id":"far","name":"可达入口","kind":"entrance","aliases":[],"point":[0.002,0.001],"accessPoint":[0.002,0.001],"parentId":"building","confidence":"surveyed"}],"network":{"nodes":[{"id":"a","point":[0.001,0.001]},{"id":"b","point":[0.002,0.001]},{"id":"c","point":[0.001,0.002]},{"id":"d","point":[0.002,0.002]}],"edges":[{"from":"a","to":"b","walk":true,"bike":true},{"from":"c","to":"d","walk":true,"bike":true}]}}"""
        val map = CampusMap.parse("""{"version":1,"campuses":[${graph.replace("%s", "tdw")},${graph.replace("%s", "gzk")}]}""").value!!
        val result = map.routePlaces("tdw", null, MapPoint(0.001, 0.001), "building", false).value!!
        assertEquals("可达入口", result.destinationEntrance)
        assertEquals("far", result.destinationEntranceId)
        assertEquals(PocketError.CACHE_MISSING, map.routePlaces("tdw", null, MapPoint(0.001, 0.001), "untrusted", false).error)
    }

    @Test fun searchRanksExactAliasPrefixContainsAndExcludesEntrances() {
        val raw = """{"version":1,"campuses":[
            {"id":"tdw","name":"唐岛湾","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],
             "places":[
                {"id":"contains","name":"前缀示例楼后缀","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"prefix","name":"示例楼附楼","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"alias","name":"别名地点","kind":"building","aliases":["示例楼"],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"exact","name":"示例·（楼）","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"door","name":"示例楼门","kind":"entrance","aliases":["示例楼"],"point":[0.001,0.001],"confidence":"surveyed"}
             ],
             "network":{"nodes":[],"edges":[]}},
            {"id":"gzk","name":"古镇口","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[],"edges":[]}}
        ]}"""
        val map = CampusMap.parse(raw).value!!
        assertEquals(listOf("exact", "alias", "prefix", "contains"), map.search("tdw", " 示 例-楼 ").map { it.id })
        assertTrue(map.search("tdw", " ·（）- ").isEmpty())
    }

    @Test fun resolvesTimetablePlacesAndRejectsAmbiguousOrConflictingNotes() {
        val raw = """{"version":1,"campuses":[
            {"id":"tdw","name":"唐岛湾","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],
             "places":[
                {"id":"south","name":"南教楼","kind":"teaching","aliases":["南教"],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"lab-d","name":"基础实验楼D区","kind":"teaching","aliases":["微","基础实验楼D","基础实验楼D座"],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"door","name":"南教1号门","kind":"entrance","aliases":[],"point":[0.001,0.001],"confidence":"surveyed"}
             ],
             "network":{"nodes":[],"edges":[]}},
            {"id":"gzk","name":"古镇口","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],
             "places":[
                {"id":"comp","name":"综合教学楼","kind":"teaching","aliases":["综教"],"point":[0.001,0.001],"confidence":"osm"}
             ],
             "network":{"nodes":[],"edges":[]}}
        ]}"""
        val map = CampusMap.parse(raw).value!!
        assertEquals("south", map.resolveTimetablePlace("南教110")?.place?.id)
        assertEquals("lab-d", map.resolveTimetablePlace("微601")?.place?.id)
        assertEquals("lab-d", map.resolveTimetablePlace("微（６０１）教室")?.place?.id)
        assertEquals("lab-d", map.resolveTimetablePlace("基础实验楼D601")?.place?.id)
        assertEquals("lab-d", map.resolveTimetablePlace("微601（示例备注）")?.place?.id)
        assertEquals("lab-d", map.resolveTimetablePlace("微601（唐岛湾校区）")?.place?.id)
        assertNull(map.resolveTimetablePlace("微报告厅"))
        assertNull(map.resolveTimetablePlace("601"))
        assertNull(map.resolveTimetablePlace("微601（古镇口校区）"))
        assertNull(map.resolveTimetablePlace("微601（东营科教园区）"))
        assertNull(map.resolveTimetablePlace("微601（南教110）"))
        assertNull(map.resolveTimetablePlace("南教1号门"))
        assertEquals("south", map.resolvePlace("tdw", "south")?.id)
        assertNull(map.resolvePlace("tdw", "door"))
    }

    @Test fun supportsPreferredEntranceAndIndoorDeparture() {
        val raw = """{"version":1,"campuses":[
            {"id":"tdw","name":"唐岛湾","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[
                {"kind":"building","points":[[0.0005,0.0005],[0.0015,0.0005],[0.0015,0.0015],[0.0005,0.0015]]}
             ],
             "places":[
                {"id":"bldg","name":"南教楼","kind":"building","aliases":[],"point":[0.001,0.001],"confidence":"osm"},
                {"id":"exit1","name":"南教东门","kind":"entrance","aliases":[],"point":[0.0016,0.001],"accessPoint":[0.002,0.001],"parentId":"bldg","confidence":"surveyed"},
                {"id":"dest","name":"图书馆","kind":"building","aliases":[],"point":[0.004,0.004],"confidence":"osm"},
                {"id":"dest-north","name":"图书馆北门","kind":"entrance","aliases":[],"point":[0.004,0.003],"accessPoint":[0.004,0.002],"parentId":"dest","confidence":"surveyed"},
                {"id":"dest-south","name":"图书馆南门","kind":"entrance","aliases":[],"point":[0.003,0.002],"accessPoint":[0.003,0.001],"parentId":"dest","confidence":"surveyed"}
             ],
             "network":{
                "nodes":[
                    {"id":"n1","point":[0.002,0.001]},
                    {"id":"n2","point":[0.003,0.001]},
                    {"id":"n3","point":[0.004,0.002]}
                ],
                "edges":[
                    {"from":"n1","to":"n2","walk":true,"bike":true},
                    {"from":"n2","to":"n3","walk":true,"bike":true},
                    {"from":"n3","to":"n2","walk":true,"bike":true},
                    {"from":"n2","to":"n1","walk":true,"bike":true}
                ]
             }},
            {"id":"gzk","name":"古镇口","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[],"edges":[]}}
        ]}"""
        val map = CampusMap.parse(raw).value!!
        val indoor = MapPoint(0.001, 0.001)
        assertTrue(map.insideCampus("tdw", indoor))
        assertTrue(map.isInsideBuilding("tdw", indoor))

        val route = map.routePlacesWithPreference(
            campus = "tdw",
            startPlaceId = null,
            startPoint = indoor,
            endPlaceId = "dest",
            bike = false,
            preferredEntranceId = "dest-north",
        ).value!!
        assertTrue(route.startFromEntrance)
        assertEquals("dest-north", route.destinationEntranceId)
        assertEquals("图书馆北门", route.destinationEntrance)
    }

    @Test fun binaryHeapPrefersFasterMultiHopOverSlowerDirectAndChecksBuildingBounds() {
        val raw = """{"version":1,"campuses":[
            {"id":"tdw","name":"唐岛湾","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[
                {"kind":"building","points":[[0.0005,0.0005],[0.0008,0.0005],[0.0008,0.0008],[0.0005,0.0008]]}
             ],
             "places":[],
             "network":{
                "nodes":[
                    {"id":"n0","point":[0.001,0.001]},
                    {"id":"n1","point":[0.0015,0.001]},
                    {"id":"n2","point":[0.002,0.001]},
                    {"id":"n3","point":[0.003,0.001]}
                ],
                "edges":[
                    {"from":"n0","to":"n3","walk":true,"bike":false},
                    {"from":"n0","to":"n1","walk":true,"bike":true},
                    {"from":"n1","to":"n2","walk":true,"bike":true},
                    {"from":"n2","to":"n3","walk":true,"bike":true}
                ]
             }},
            {"id":"gzk","name":"古镇口","bounds":[0,0,1,1],"areas":[[[0,0],[1,0],[1,1],[0,1]]],"geometry":[],"places":[],"network":{"nodes":[],"edges":[]}}
        ]}"""
        val map = CampusMap.parse(raw).value!!
        assertTrue(map.isInsideBuilding("tdw", MapPoint(0.0006, 0.0006)))
        assertFalse(map.isInsideBuilding("tdw", MapPoint(0.001, 0.001)))
        assertFalse(map.isInsideBuilding("tdw", MapPoint(0.0004, 0.0006)))

        val route = assertNotNull(map.route("tdw", MapPoint(0.001, 0.001), MapPoint(0.003, 0.001), bike = true).value)
        assertEquals(4, route.points.size)
        assertEquals(0, route.bikeFromIndex)
        assertEquals(3, route.walkFromIndex)
    }
}
