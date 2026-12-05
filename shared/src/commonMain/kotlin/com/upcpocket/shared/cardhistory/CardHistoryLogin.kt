package com.upcpocket.shared.cardhistory

import com.upcpocket.shared.network.*
import com.upcpocket.shared.timetable.TimetableAuthorization
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow

class CardHistoryLogin internal constructor() {
    internal val lifetime = Job()
    private val authorization = MutableStateFlow<TimetableAuthorization?>(null)
    private val officialPending = MutableStateFlow(false)
    internal fun setOfficialPending(value: Boolean) { officialPending.value = value }
    fun canContinueOfficial(): Boolean {
        if (!officialPending.value || !lifetime.isActive) return false
        val gate = authorization.value ?: return false
        return try { var allowed = false; gate.run { allowed = officialPending.value && lifetime.isActive }; allowed } catch (_: Exception) { false }
    }
    internal fun bindAuthorization(value: TimetableAuthorization) { authorization.value = value }
    val loginUrl: String get() = CARD_ENTRY
    fun cancelRequests() {
        officialPending.value = false
        val gate = authorization.value
        if (gate == null) { lifetime.cancel(); return }
        try { gate.run { lifetime.cancel() } } catch (_: Exception) { lifetime.cancel() }
    }
    fun isOfficialResult(url: String, method: String, isMainFrame: Boolean): Boolean =
        lifetime.isActive && isMainFrame && method.equals("GET", true) && cardUrl(url)?.let { cardResult(it, true) } != null
    fun upgradeWebNavigation(url: String, method: String, isMainFrame: Boolean): String? {
        if (!lifetime.isActive || !isMainFrame || !method.equals("GET", true) || !url.startsWith("http://", true)) return null
        val base = cardUrl(CARD_ORIGIN + "/") ?: return null
        return cardHop(base, url)?.takeIf(::cardCallback)?.toString()
    }
    fun allowsWebNavigation(url: String, method: String, isMainFrame: Boolean): Boolean {
        if (!lifetime.isActive || isOfficialResult(url, method, isMainFrame)) return false
        if (isMainFrame && method.equals("GET", true) && url == CARD_ENTRY) return true
        if (!cardRawQuerySafe(url)) return false
        val parsed = parseLoginUrl(url) ?: return false
        if (parsed.fragment.isNotEmpty()) return false
        if (parsed.host == CAS_HOST) {
            if (parsed.encodedPath == "/cas/login" && (method.equals("GET", true) || method.equals("POST", true))) return cardLogin(parsed)
            return !isMainFrame && method.equals("GET", true) && parsed.encodedPath.startsWith("/cas/")
        }
        if (parsed.host != CARD_HOST || !method.equals("GET", true)) return false
        if (isMainFrame) return cardCallback(parsed)
        return parsed.encodedPath.startsWith("/berserker-auth/cas/") || parsed.encodedPath.startsWith("/plat/")
    }
}
