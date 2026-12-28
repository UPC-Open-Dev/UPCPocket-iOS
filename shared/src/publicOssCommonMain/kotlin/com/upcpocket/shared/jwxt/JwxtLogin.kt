package com.upcpocket.shared.jwxt

import kotlinx.coroutines.Job

/** One isolated, cancellable JWXT attempt. */
class JwxtLogin internal constructor() {
    internal val lifetime = Job()

    val loginUrl: String get() = ""

    fun canContinueOfficial(): Boolean = false

    fun isWebCallback(url: String): Boolean = false

    fun allowsWebNavigation(url: String): Boolean = false

    fun cancelRequests() = lifetime.cancel()
}
