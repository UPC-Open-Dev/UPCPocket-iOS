package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job

class EStationPersonalLogin internal constructor() {
    internal val lifetime = Job()

    fun cancelRequests() = lifetime.cancel()

    val loginUrl: String get() = ""

    fun isLandingPage(url: String): Boolean = false

    fun allowsNavigation(url: String): Boolean = false
}

class EStationWebCookie(
    internal val name: String,
    internal val value: String,
    internal val domain: String,
    internal val path: String,
    internal val expiresAtEpochMillis: Long,
) {
    // WebKit's existing public cookie bridge does not provide these attributes.
    internal var secure: Boolean? = null
    internal var httpOnly: Boolean? = null
    internal var hostOnly: Boolean? = null
    override fun toString(): String = "EStationWebCookie([redacted])"
}

enum class EStationPersonalSection { PENDING, APPLICATIONS }

class EStationPersonalItem internal constructor(
    val rowKey: Int,
    val title: String,
    val status: String?,
    val currentNode: String?,
    val createdAt: String?,
    val thirdParty: Boolean,
    val progressPercent: Int?,
    val nodeCount: Int?,
)

class EStationPersonalPage internal constructor(
    val items: List<EStationPersonalItem>,
    val total: Int,
    val page: Int,
    val pageSize: Int,
    val hasMore: Boolean,
    val pageInRange: Boolean,
    val completeForPage: Boolean,
)

class EStationPersonalRepository internal constructor() {
    suspend fun beginLogin(): EStationPersonalLogin = EStationPersonalLogin()

    suspend fun end(login: EStationPersonalLogin) = login.cancelRequests()

    suspend fun completeLogin(login: EStationPersonalLogin, landingUrl: String, cookies: List<EStationWebCookie>): PocketResult<EStationPersonalLogin> = closedSourceResult()

    suspend fun completeAuthorizedLogin(login: EStationPersonalLogin, landingUrl: String, cookies: List<EStationWebCookie>, authorization: TimetableAuthorization): PocketResult<EStationPersonalLogin> = closedSourceResult()

    suspend fun completeSavedLogin(login: EStationPersonalLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<EStationPersonalLogin> = closedSourceResult()

    suspend fun loadPage(login: EStationPersonalLogin, section: EStationPersonalSection, page: Int): PocketResult<EStationPersonalPage> = closedSourceResult()
}
