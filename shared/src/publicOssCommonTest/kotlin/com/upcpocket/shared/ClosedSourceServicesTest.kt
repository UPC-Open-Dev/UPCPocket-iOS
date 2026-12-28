package com.upcpocket.shared

import com.upcpocket.shared.campusmap.CampusMap
import com.upcpocket.shared.campusmap.FloorPlanRoomNumberBridge
import com.upcpocket.shared.classroom.Campus
import com.upcpocket.shared.classroom.FreeClassroomQuery
import com.upcpocket.shared.estation.EStationPersonalSection
import com.upcpocket.shared.jwxt.JwxtExamProtocol
import com.upcpocket.shared.jwxt.JwxtExamStatus
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ClosedSourceServicesTest {
    private val authorization = TimetableAuthorization { error("Closed interface requested authorization") }

    private fun assertClosed(vararg results: PocketResult<*>) {
        results.forEach { result ->
            assertEquals(PocketError.CLOSED_SOURCE, result.error)
            assertNull(result.value)
        }
    }

    @Test fun publicQueriesAndMapParsingFailClosed() = runTest {
        val query = FreeClassroomQuery(Campus.GUZHENKOU, "2026-12-08", "", listOf(1))
        assertClosed(
            UpcPocket.classrooms.query(query),
            UpcPocket.classrooms.schedule("fixture-101", "2026-09-07"),
            UpcPocket.eStation.loadCatalog(),
            UpcPocket.power.fetchBuildings(),
            UpcPocket.power.queryTangdaowan("example", "101"),
            CampusMap.parse("{}"),
        )
        assertNull(UpcPocket.power.guzhenkouUrl("12345678"))
        assertTrue(FloorPlanRoomNumberBridge.matchOffsets("101").isEmpty())
        assertEquals(JwxtExamStatus.CLOSED_SOURCE, JwxtExamProtocol.parseIdentity("").status)
        assertEquals(JwxtExamStatus.CLOSED_SOURCE, JwxtExamProtocol.parseOptions("").status)
        assertEquals(JwxtExamStatus.CLOSED_SOURCE, JwxtExamProtocol.parseArrangements("").status)
    }

    @Test fun authenticationAndReadsNeverReturnSessionsOrEmptySuccess() = runTest {
        val grades = UpcPocket.createGradesRepository()
        val gradeLogin = grades.beginLogin()
        assertClosed(
            grades.completeSavedLogin(gradeLogin, "example", "example", authorization),
            grades.completeLogin(gradeLogin, "", emptyList()),
            grades.syncTerms(gradeLogin),
        )
        assertEquals("", gradeLogin.loginUrl)
        assertFalse(gradeLogin.allowsNavigation("https://example.invalid"))

        val station = UpcPocket.createEStationPersonalRepository()
        val stationLogin = station.beginLogin()
        assertClosed(
            station.completeAuthorizedLogin(stationLogin, "", emptyList(), authorization),
            station.loadPage(stationLogin, EStationPersonalSection.PENDING, 1),
        )

        val exams = UpcPocket.createJwxtExamsRepository()
        val examLogin = exams.beginLogin()
        assertClosed(
            exams.completeSavedLogin(examLogin, "example", "example", authorization),
            exams.completeWebCallback(examLogin, "", authorization),
            exams.query(examLogin, "", ""),
            exams.loadClassroomOptions(examLogin, null, null, null),
        )
        assertEquals("", examLogin.loginUrl)
        assertFalse(examLogin.canContinueOfficial())
        assertFalse(examLogin.isWebCallback("https://example.invalid/sso.jsp?ticket=ST-fixture"))
        assertFalse(examLogin.allowsWebNavigation("https://example.invalid/cas/login"))

        val card = UpcPocket.createCardHistoryRepository()
        val cardLogin = card.beginLogin()
        assertClosed(
            card.loadFirstPage(cardLogin, "example", "example", authorization),
            card.completeOfficialResult(cardLogin, "", authorization),
        )
        assertFalse(cardLogin.canContinueOfficial())

        val activities = UpcPocket.createShiguangActivitiesRepository()
        val activityLogin = activities.beginLogin()
        assertClosed(
            activities.completeWebCallback(activityLogin, "", authorization),
            activities.page(activityLogin, 1, ""),
        )
        assertFalse(activityLogin.canContinueOfficial())

        val library = UpcPocket.createTangdaowanLoginRepository()
        val chaoxing = UpcPocket.createChaoxingLoginRepository()
        assertClosed(
            library.completeSavedLogin(library.beginLogin(), "example", "example", authorization),
            chaoxing.completeSavedLogin(chaoxing.beginLogin(), "example", "example", authorization),
        )
    }
}
