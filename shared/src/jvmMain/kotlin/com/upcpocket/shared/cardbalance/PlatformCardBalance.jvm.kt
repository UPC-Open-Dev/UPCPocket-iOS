package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.network.platformHttpClient
import kotlin.time.Clock

internal actual fun platformCardBalanceRepository(): CardBalanceRepository = CardBalanceRepository(
    InMemoryCardBalanceStore(),
    CardBalanceClient(platformHttpClient()),
    Clock.System,
)
