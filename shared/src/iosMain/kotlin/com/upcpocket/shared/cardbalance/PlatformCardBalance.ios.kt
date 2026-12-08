package com.upcpocket.shared.cardbalance

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.io.files.Path
import platform.Foundation.NSApplicationSupportDirectory
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSUserDomainMask

@OptIn(ExperimentalForeignApi::class)
internal actual fun platformCardBalanceRepository(): CardBalanceRepository {
    val directory = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, true)
        .firstOrNull() as? String
    return CardBalanceRepository(
        FileCardBalanceStore(directory?.let { Path(it, "UPCPocketKit") }),
    )
}
