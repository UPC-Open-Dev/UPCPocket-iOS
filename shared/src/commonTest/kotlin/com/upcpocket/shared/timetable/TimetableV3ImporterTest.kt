package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TimetableV3ImporterTest {
    @Test fun importsCompleteTermAndPreservesOverlappingAndSplitClasses() {
        val result = TimetableV3Importer.parse(document(), 1000)
        val value = assertNotNull(result.value)
        assertNull(result.error)
        assertEquals("2026-08-31", value.term.startDate)
        assertEquals(2, value.weeks.size)
        assertEquals(3, value.courseCount)
        assertEquals(listOf(1, 1, 5), value.weeks.first().meetings.map { it.startPeriod })
        assertEquals(3, value.weeks.first().meetings.map { it.id }.toSet().size)
        assertEquals("08:00–08:45", value.weeks.first().meetings.single { it.name == "电路" }.importedClock)
        assertTrue(value.weeks.last().meetings.isEmpty())
    }

    @Test fun acceptsUnpaddedTermStartDate() {
        val result = TimetableV3Importer.parse(document().replace("\"startDay\":\"2026-08-31\"", "\"startDay\":\"2026-8-31\""), 0)
        assertEquals("2026-08-31", assertNotNull(result.value).term.startDate)
        assertNull(result.error)
    }

    @Test fun rejectsFailedMissingDuplicateAndMisalignedWeeksAndWrongCourseWeeks() {
        val original = document()
        val invalid = listOf(
            original.replace("\"errors\":[]", "\"errors\":[2]"),
            original.replace("\"totalWeeks\":2", "\"totalWeeks\":3"),
            original.replace("\"week\":2", "\"week\":1"),
            original.replace("2026-09-08", "2026-09-09"),
            original.replace("\"week\":\"1\"", "\"week\":\"2\""),
            original.replace("\"version\":3", "\"version\":\"3\""),
            original.replace("电路", "\uFFFD"),
        )
        invalid.forEach { raw ->
            val result = TimetableV3Importer.parse(raw, 0)
            assertNull(result.value, raw)
            assertNotNull(result.error)
        }
    }

    @Test fun rejectsMalformedWeekStructureSeparatelyFromWeekContent() {
        val original = document()
        val shortClasses = original.replace("\"classes\":[{},{},{},{},{},{},{}]", "\"classes\":[]")
        val shortDates = original.replace("\"dates\":[\"2026-09-07\",\"2026-09-08\",\"2026-09-09\",\"2026-09-10\",\"2026-09-11\",\"2026-09-12\",\"2026-09-13\"]", "\"dates\":[]")
        assertEquals(PocketError.INVALID_INPUT, TimetableV3Importer.parse(shortClasses, 0).error)
        assertEquals(PocketError.INVALID_INPUT, TimetableV3Importer.parse(shortDates, 0).error)
        assertEquals(PocketError.PROTOCOL, TimetableV3Importer.parse(original.replace("2026-09-08", "2026-09-09"), 0).error)
        assertEquals(PocketError.PROTOCOL, TimetableV3Importer.parse(original.replace("[1,\"5.0\"]", "[]"), 0).error)
    }

    private fun document(): String = """
        {
          "version":3,"encoding":"UTF-8","errors":[],
          "term":{"year":"2026-2027","term":"1","startDay":"2026-08-31","totalWeeks":2},
          "weeks":[
            {"week":1,"dates":["2026-08-31","2026-09-01","2026-09-02","2026-09-03","2026-09-04","2026-09-05","2026-09-06"],
             "classes":[{"c_1":[{"course_name":"信号","lessArr":[1,"5.0"],"week":"1"},{"course_name":"电路","lessArr":[1],"course_time":"8:00~8:45","week":"1"}]},{},{},{},{},{},{}]},
            {"week":2,"dates":["2026-09-07","2026-09-08","2026-09-09","2026-09-10","2026-09-11","2026-09-12","2026-09-13"],
             "classes":[{},{},{},{},{},{},{}]}
          ]
        }
    """.trimIndent()
}
