package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.StudentIdFormat
import com.upcpocket.shared.pocketResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class CardBalanceRepository internal constructor(private val store: CardBalanceStore) {
    private val stateLock = Mutex()

    fun isValidStudentId(value: String): Boolean = StudentIdFormat.isValid(value)

    suspend fun cached(accountVersion: String, studentId: String): PocketResult<CardBalanceState> = pocketResult {
        if (accountVersion.isBlank() || !StudentIdFormat.isValid(studentId)) fail(PocketError.INVALID_INPUT)
        stateLock.withLock { store.read(accountVersion, studentId) }
    }

    suspend fun refresh(
        accountVersion: String,
        studentId: String,
        authorization: TimetableAuthorization,
    ): PocketResult<CardBalanceState> = closedSourceResult()

    suspend fun clear(): PocketResult<Boolean> = stateLock.withLock {
        pocketResult {
            withContext(NonCancellable) {
                store.clear()
                true
            }
        }
    }
}
