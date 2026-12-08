package com.upcpocket.shared.shiguang

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job

/** An isolated attempt; WebKit must only pass a main-frame GET callback to the repository. */
class ShiguangLogin internal constructor() {
    internal val lifetime = Job()

    fun canContinueOfficial(): Boolean = false

    val loginUrl: String get() = ""

    fun isWebCallback(url: String): Boolean = false

    fun allowsWebNavigation(url: String): Boolean = false

    fun cancelRequests() = lifetime.cancel()
}

class ShiguangActivitiesRepository internal constructor() {
    suspend fun beginLogin(): ShiguangLogin = ShiguangLogin()

    suspend fun end(login: ShiguangLogin) = login.cancelRequests()

    suspend fun completeSavedLogin(login: ShiguangLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<ShiguangActivityPage> = closedSourceResult()

    suspend fun completeWebCallback(login: ShiguangLogin, rawCallback: String, authorization: TimetableAuthorization): PocketResult<ShiguangActivityPage> = closedSourceResult()

    suspend fun page(login: ShiguangLogin, page: Int, keyword: String): PocketResult<ShiguangActivityPage> = closedSourceResult()

    suspend fun detail(login: ShiguangLogin, activity: ShiguangActivity): PocketResult<ShiguangActivityDetail> = closedSourceResult()
}
