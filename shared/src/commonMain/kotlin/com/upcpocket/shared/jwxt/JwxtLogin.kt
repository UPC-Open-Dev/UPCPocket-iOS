// JWXT protocol references UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow

/** One isolated, cancellable JWXT attempt. */
class JwxtLogin internal constructor() {
    internal val lifetime = Job()
    private val gate = MutableStateFlow<TimetableAuthorization?>(null)
    internal fun bind(value: TimetableAuthorization) { gate.value = value }
    fun cancelRequests() {
        val current = gate.value
        if (current == null) { lifetime.cancel(); return }
        try { current.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
}
