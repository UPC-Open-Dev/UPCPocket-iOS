package com.upcpocket.shared.cardbalance


internal actual fun platformCardBalanceRepository(): CardBalanceRepository = CardBalanceRepository(
    InMemoryCardBalanceStore(),
)
