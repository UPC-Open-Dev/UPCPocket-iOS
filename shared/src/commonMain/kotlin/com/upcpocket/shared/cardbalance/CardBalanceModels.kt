package com.upcpocket.shared.cardbalance

internal fun formatCents(cents: Long): String {
    val sign = if (cents < 0) "-" else ""
    val abs = if (cents == Long.MIN_VALUE) Long.MAX_VALUE else kotlin.math.abs(cents)
    val yuan = abs / 100
    val fen = (abs % 100).toString().padStart(2, '0')
    return "$sign$yuan.$fen"
}

class CardBalanceSnapshot internal constructor(
    val accountVersion: String,
    val studentId: String,
    val balanceCents: Long,
    val transitionCents: Long,
    val fetchedAtEpochMillis: Long,
) {
    val totalCents: Long get() = balanceCents + transitionCents
    val balanceText: String get() = formatCents(balanceCents)
    val transitionText: String get() = formatCents(transitionCents)
    val totalBalanceText: String get() = formatCents(totalCents)
}

class CardBalanceSample internal constructor(
    val fetchedAtEpochMillis: Long,
    val balanceCents: Long,
    val transitionCents: Long,
) {
    val totalCents: Long get() = balanceCents + transitionCents
    val totalBalanceText: String get() = formatCents(totalCents)
}

class CardBalanceState internal constructor(
    val snapshot: CardBalanceSnapshot?,
    val history: List<CardBalanceSample>,
)
