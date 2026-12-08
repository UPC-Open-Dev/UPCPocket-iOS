package com.upcpocket.shared.jwxt

/** Compatibility entry points for exam parsing. The public build ships no parser. */
object JwxtExamProtocol {
    fun parseIdentity(html: String): JwxtIdentityResult = JwxtIdentityResult(JwxtExamStatus.CLOSED_SOURCE, null)

    fun parseOptions(html: String): JwxtExamOptionsResult = JwxtExamOptionsResult(JwxtExamStatus.CLOSED_SOURCE, emptyList(), emptyList())

    fun parseArrangements(html: String): JwxtExamResult = JwxtExamResult(JwxtExamStatus.CLOSED_SOURCE, emptyList())
}
