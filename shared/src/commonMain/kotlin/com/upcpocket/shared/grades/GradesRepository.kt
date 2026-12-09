package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization

class GradesRepository internal constructor() {
    suspend fun beginLogin(): GradesLogin = GradesLogin()

    suspend fun end(login: GradesLogin) = login.cancelRequests()

    suspend fun completeLogin(login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>): PocketResult<GradesIndex> = closedSourceResult()

    suspend fun completeAuthorizedLogin(login: GradesLogin, landingUrl: String, cookies: List<GradesWebCookie>, authorization: TimetableAuthorization): PocketResult<GradesIndex> = closedSourceResult()

    suspend fun completeSavedLogin(login: GradesLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<GradesIndex> = closedSourceResult()

    suspend fun syncTerms(login: GradesLogin): PocketResult<GradesReport> = closedSourceResult()

    suspend fun syncTermsWhileCurrent(
        login: GradesLogin,
        isCurrent: () -> Boolean,
    ): PocketResult<GradesReport> = closedSourceResult()
}
