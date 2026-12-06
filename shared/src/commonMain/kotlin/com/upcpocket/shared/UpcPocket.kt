package com.upcpocket.shared

import com.upcpocket.shared.library.ChaoxingLoginRepository
import com.upcpocket.shared.library.TangdaowanLoginRepository
import com.upcpocket.shared.grades.GradesHttp
import com.upcpocket.shared.grades.GradesRepository
import com.upcpocket.shared.cardbalance.CardBalanceRepository
import com.upcpocket.shared.cardbalance.platformCardBalanceRepository
import com.upcpocket.shared.classroom.FreeClassroomRepository
import com.upcpocket.shared.cardhistory.CardHistoryRepository
import com.upcpocket.shared.estation.EStationPersonalRepository
import com.upcpocket.shared.estation.EStationHttp
import com.upcpocket.shared.estation.EStationRepository
import com.upcpocket.shared.jwxt.JwxtExamsRepository
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.platformHttpClient
import com.upcpocket.shared.power.PowerRepository
import com.upcpocket.shared.power.platformPowerRepository
import com.upcpocket.shared.shiguang.ShiguangActivitiesRepository
import com.upcpocket.shared.timetable.TimetableRepository
import com.upcpocket.shared.timetable.platformTimetableCache
import kotlin.time.Clock

/** Shared repositories for all scenes in the app process. */
object UpcPocket {
    private val http by lazy { SchoolHttp(platformHttpClient()) }
    private val gradesHttp by lazy { GradesHttp(platformHttpClient()) }

    val timetable: TimetableRepository by lazy {
        TimetableRepository(http, platformTimetableCache(), Clock.System)
    }

    val classrooms: FreeClassroomRepository by lazy { FreeClassroomRepository(http, Clock.System) }

    fun createGradesRepository(): GradesRepository = GradesRepository(gradesHttp, Clock.System)

    fun createTangdaowanLoginRepository(): TangdaowanLoginRepository = TangdaowanLoginRepository(http, Clock.System)

    fun createChaoxingLoginRepository(): ChaoxingLoginRepository = ChaoxingLoginRepository(http, Clock.System)

    fun createJwxtExamsRepository(): JwxtExamsRepository = JwxtExamsRepository(http, Clock.System)

    fun createShiguangActivitiesRepository(): ShiguangActivitiesRepository = ShiguangActivitiesRepository(http, Clock.System)

    fun createCardHistoryRepository(): CardHistoryRepository = CardHistoryRepository(http, Clock.System)

    val power: PowerRepository by lazy { platformPowerRepository() }

    val cardBalance: CardBalanceRepository by lazy { platformCardBalanceRepository() }

    private val eStationPersonalClient by lazy { platformHttpClient() }
    fun createEStationPersonalRepository(): EStationPersonalRepository =
        EStationPersonalRepository(eStationPersonalClient, Clock.System)

    val eStation: EStationRepository by lazy { EStationRepository(EStationHttp(platformHttpClient())) }
}
