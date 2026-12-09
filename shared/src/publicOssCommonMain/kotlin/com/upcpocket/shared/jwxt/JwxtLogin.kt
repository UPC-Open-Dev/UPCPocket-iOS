package com.upcpocket.shared.jwxt

import kotlinx.coroutines.Job

/** One isolated, cancellable JWXT attempt. */
class JwxtLogin internal constructor() {
    internal val lifetime = Job()

    fun cancelRequests() = lifetime.cancel()
}
