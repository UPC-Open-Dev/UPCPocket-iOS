package com.upcpocket.shared.library

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job

class ChaoxingSessionToken internal constructor() {
    fun takeIfCurrent(): String? = null

    override fun toString(): String = "ChaoxingSessionToken([redacted])"
}

class ChaoxingLogin internal constructor() {
    internal val lifetime = Job()

    fun cancelRequests() = lifetime.cancel()
}

class ChaoxingLoginRepository internal constructor() {
    suspend fun beginLogin(): ChaoxingLogin = ChaoxingLogin()

    suspend fun end(login: ChaoxingLogin) = login.cancelRequests()

    suspend fun completeSavedLogin(
        login: ChaoxingLogin,
        username: String,
        password: String,
        authorization: TimetableAuthorization,
    ): PocketResult<ChaoxingSessionToken> = closedSourceResult()
}
