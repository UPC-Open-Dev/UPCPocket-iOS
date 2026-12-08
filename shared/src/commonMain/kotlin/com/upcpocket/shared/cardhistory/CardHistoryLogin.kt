package com.upcpocket.shared.cardhistory

import kotlinx.coroutines.Job

class CardHistoryLogin internal constructor() {
    internal val lifetime = Job()

    fun canContinueOfficial(): Boolean = false

    val loginUrl: String get() = ""

    fun cancelRequests() = lifetime.cancel()

    fun isOfficialResult(url: String, method: String, isMainFrame: Boolean): Boolean = false

    fun upgradeWebNavigation(url: String, method: String, isMainFrame: Boolean): String? = null

    fun allowsWebNavigation(url: String, method: String, isMainFrame: Boolean): Boolean = false
}
