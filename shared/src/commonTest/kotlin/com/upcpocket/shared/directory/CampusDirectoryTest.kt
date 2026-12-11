package com.upcpocket.shared.directory

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CampusDirectoryTest {
    private val raw = """{"offices":[{"id":"a","unit":"教务处","aliases":["教务"],"name":"学籍科","campus":"tdw","address":"办公楼","phones":[{"number":"0532-86981600"}],"sources":["https://jwc.upc.edu.cn/list.htm"]},{"id":"b","unit":"学院","name":"办公室","campus":"gzk","phones":[{"number":"86981601"}],"sources":["https://upol.upc.edu.cn/"]}]}"""
    @Test fun groupsUnitsAndKeepsSchoolWideOffices() {
        val data = """{"units":[{"id":"college","name":"学院","college":true},{"id":"office","name":"教务处"}],"offices":[{"id":"a","unitId":"college","unit":"学院","name":"办公室","campus":"all","address":"办公楼","sources":["https://jwc.upc.edu.cn/"]},{"id":"b","unitId":"office","unit":"教务处","name":"学籍科","campus":"tdw","address":"办公楼","sources":["https://jwc.upc.edu.cn/"]}]}"""
        val directory = CampusDirectory.parse(data)!!
        assertEquals(listOf("college", "office"), directory.unitsForCampus("all").map { it.id })
        assertEquals(listOf("college"), directory.unitsForCampus("gzk").map { it.id })
        assertEquals(listOf("a"), directory.officesForUnit("college", "all").map { it.id })
        assertNull(CampusDirectory.parse(data.replace("\"unitId\":\"college\"", "\"unitId\":\"unknown\"")))
    }
    @Test fun filtersByCampusAndAllTerms() {
        val directory = CampusDirectory.parse(raw)!!
        assertEquals(listOf("a"), directory.search("tdw", "教务 81600").map { it.id })
        assertEquals(listOf("a"), directory.search("tdw", "办公 81600 教务" ).map { it.id })
        assertEquals(emptyList(), directory.search("tdw", "办公 81601"))
        assertEquals(emptyList(), directory.search("tdw", "教务处学籍科"))
        assertEquals(emptyList(), directory.search("gzk", "学籍"))
        assertEquals(1, directory.search("gzk", "").size)
        assertEquals(emptyList(), directory.search("unknown", ""))
    }
    @Test fun rejectsInvalidAndUnsafeData() {
        assertNull(CampusDirectory.parse("not json"))
        assertNull(CampusDirectory.parse(raw.replace("https://jwc.upc.edu.cn/list.htm", "http://jwc.upc.edu.cn/")))
        assertNull(CampusDirectory.parse(raw.replace("0532-86981600", "12800000000")))
        assertNull(CampusDirectory.parse("""{"offices":[{"id":"empty","unit":"学院","name":"办公室","campus":"tdw","sources":["https://upol.upc.edu.cn/"]}]}"""))
    }
    @Test fun acceptsSchoolWideAndHotlineAndDutiedOfficesWithoutPhones() {
        val extended = """{"offices":[
            {"id":"all1","unit":"外国语学院","name":"研究生招生","campus":"all","phones":[{"number":"0532-86983229"}],"sources":["https://wy.upc.edu.cn/"]},
            {"id":"hot1","unit":"继续教育学院","category":"培训","duties":"成人招生服务","name":"服务中心","campus":"tdw","address":"培训楼","phones":[{"number":"400-640-1953","label":"服务"}],"sources":["https://dce.upc.edu.cn/"]},
            {"id":"duty1","unit":"普通话测试站","duties":"普通话水平测试报名","name":"测试站","campus":"tdw","sources":["https://wy.upc.edu.cn/"]}
        ]}"""
        val directory = CampusDirectory.parse(extended)!!
        assertEquals(listOf("all1", "hot1", "duty1"), directory.search("tdw", "").map { it.id })
        assertEquals(listOf("all1"), directory.search("gzk", "").map { it.id })
        assertEquals(listOf("all1", "hot1", "duty1"), directory.search("all", "").map { it.id })
        assertEquals(listOf("hot1"), directory.search("tdw", "400-640-1953 培训").map { it.id })
        assertEquals(listOf("duty1"), directory.search("tdw", "普通话测试").map { it.id })
    }

    @Test fun loadsDongyingAndPreservesOfficialDirectoryFields() {
        val updated = """{"units":[{"id":"logistics","name":"后勤","introduction":"报修指南","aliases":["后勤保障"]}],
            "offices":[{"id":"dy1","unitId":"logistics","name":"维修","campus":"dy","region":"东营科教园区",
            "consultations":["供暖"],"email":"test@upc.edu.cn","phones":[{"number":"0546-8392644"},{"number":"18562521585"}],
            "sources":["https://hqc.upc.edu.cn/"]}]}"""
        val directory = CampusDirectory.parse(updated)!!
        val office = directory.search("dy", "后勤保障 供暖 东营").single()
        assertEquals("后勤", office.unit)
        assertEquals("test@upc.edu.cn", office.email)
        assertEquals("报修指南", directory.unitsForCampus("dy").single().introduction)
        assertEquals(emptyList(), directory.search("tdw", ""))
        assertNull(CampusDirectory.parse(updated.replace("0546-8392644", "0546-839264")))
        assertNull(CampusDirectory.parse(updated.replace("https://hqc.upc.edu.cn/", "https://hqc.upc.edu.cn.invalid/")))
    }

    @Test fun parsesOptionalMapTargetAndRejectsMalformedTargets() {
        val withTarget = """{"offices":[{"id":"a","unit":"教务处","name":"学籍科","campus":"tdw","address":"行政楼101","phones":[{"number":"0532-86981600"}],"sources":["https://jwc.upc.edu.cn/"],"mapTarget":{"campus":"tdw","placeId":"admin","name":"行政楼"}}]}"""
        val parsed = CampusDirectory.parse(withTarget)!!
        val office = parsed.search("tdw", "学籍科").single()
        assertEquals(DirectoryMapTarget("tdw", "admin", "行政楼"), office.mapTarget)

        assertNull(CampusDirectory.parse(withTarget.replace("\"campus\":\"tdw\",\"placeId\"", "\"campus\":\"other\",\"placeId\"")))
        assertNull(CampusDirectory.parse(withTarget.replace("\"placeId\":\"admin\"", "\"placeId\":\"\"")))
    }
}
