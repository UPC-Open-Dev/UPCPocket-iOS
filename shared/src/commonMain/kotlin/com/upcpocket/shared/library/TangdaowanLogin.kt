package com.upcpocket.shared.library

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job

class TangdaowanAppToken internal constructor() {
    fun takeIfCurrent(): String? = null

    override fun toString(): String = "TangdaowanAppToken([redacted])"
}

class TangdaowanLogin internal constructor() {
    internal val lifetime = Job()

    fun cancelRequests() = lifetime.cancel()
}

class TangdaowanLoginRepository internal constructor() {
    suspend fun beginLogin(): TangdaowanLogin = TangdaowanLogin()

    suspend fun end(login: TangdaowanLogin) = login.cancelRequests()

    suspend fun completeSavedLogin(login: TangdaowanLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<TangdaowanAppToken> = closedSourceResult()
}
