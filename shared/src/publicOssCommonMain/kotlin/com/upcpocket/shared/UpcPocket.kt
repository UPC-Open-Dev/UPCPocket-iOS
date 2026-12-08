package com.upcpocket.shared

import com.upcpocket.shared.library.ChaoxingLoginRepository
import com.upcpocket.shared.library.TangdaowanLoginRepository
import com.upcpocket.shared.grades.GradesRepository
import com.upcpocket.shared.cardbalance.CardBalanceRepository
import com.upcpocket.shared.cardbalance.platformCardBalanceRepository
import com.upcpocket.shared.classroom.FreeClassroomRepository
import com.upcpocket.shared.cardhistory.CardHistoryRepository
import com.upcpocket.shared.estation.EStationPersonalRepository
import com.upcpocket.shared.estation.EStationRepository
import com.upcpocket.shared.jwxt.JwxtExamsRepository
import com.upcpocket.shared.power.PowerRepository
import com.upcpocket.shared.power.platformPowerRepository
import com.upcpocket.shared.shiguang.ShiguangActivitiesRepository
import com.upcpocket.shared.timetable.TimetableRepository
import com.upcpocket.shared.timetable.platformTimetableCache

/** Shared repositories for all scenes in the app process. */
object UpcPocket {
    val timetable: TimetableRepository by lazy {
        TimetableRepository(platformTimetableCache())
    }

    val classrooms: FreeClassroomRepository by lazy { FreeClassroomRepository() }

    fun createGradesRepository(): GradesRepository = GradesRepository()

    fun createTangdaowanLoginRepository(): TangdaowanLoginRepository = TangdaowanLoginRepository()

    fun createChaoxingLoginRepository(): ChaoxingLoginRepository = ChaoxingLoginRepository()

    fun createJwxtExamsRepository(): JwxtExamsRepository = JwxtExamsRepository()

    fun createShiguangActivitiesRepository(): ShiguangActivitiesRepository = ShiguangActivitiesRepository()

    fun createCardHistoryRepository(): CardHistoryRepository = CardHistoryRepository()

    val power: PowerRepository by lazy { platformPowerRepository() }

    val cardBalance: CardBalanceRepository by lazy { platformCardBalanceRepository() }

    fun createEStationPersonalRepository(): EStationPersonalRepository =
        EStationPersonalRepository()

    val eStation: EStationRepository by lazy { EStationRepository() }
}
