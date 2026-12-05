// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.cardhistory

class CardHistoryRow internal constructor(
    val id: String,
    val title: String,
    val time: String,
    val category: String,
    val amountFen: Long,
) {
    override fun toString(): String = "CardHistoryRow([redacted])"
}

class CardHistoryPage internal constructor(
    val rows: List<CardHistoryRow>,
    val total: Int,
    val pages: Int,
    val hasMore: Boolean,
)
