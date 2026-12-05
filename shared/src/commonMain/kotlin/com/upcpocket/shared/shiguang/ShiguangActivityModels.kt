package com.upcpocket.shared.shiguang

/** Only the two read-only detail types recognized by the school activity list. */
enum class ShiguangActivityKind { ACTIVITY, SOCIAL_PRACTICE }

class ShiguangActivity internal constructor(
    val id: String,
    val kind: ShiguangActivityKind,
    val title: String,
    val fields: Map<String, String>,
)

class ShiguangActivityPage internal constructor(
    val page: Int,
    val totalPages: Int?,
    val items: List<ShiguangActivity>,
) {
    /** Null means no known next page, including when the server omits a page count. */
    val nextPage: Int? get() = totalPages?.takeIf { page < it }?.let { page + 1 }
}

class ShiguangActivityDetail internal constructor(
    val title: String,
    val description: String?,
    val fields: Map<String, String>,
)

internal class ShiguangActivityRequest(val path: String, val parameters: Map<String, String>)
