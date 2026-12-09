package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.*
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization

class CardHistoryRepository internal constructor() {
    suspend fun beginLogin(): CardHistoryLogin = CardHistoryLogin()

    suspend fun end(login: CardHistoryLogin) = login.cancelRequests()

    suspend fun loadFirstPage(login: CardHistoryLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<CardHistoryPage> = closedSourceResult()

    suspend fun completeOfficialResult(login: CardHistoryLogin, resultUrl: String, authorization: TimetableAuthorization): PocketResult<CardHistoryPage> = closedSourceResult()
}
