package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.network.platformHttpClient
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.io.files.Path
import platform.Foundation.NSApplicationSupportDirectory
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSUserDomainMask
import kotlin.time.Clock

@OptIn(ExperimentalForeignApi::class)
internal actual fun platformCardBalanceRepository(): CardBalanceRepository {
    val directory = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, true)
        .firstOrNull() as? String
    return CardBalanceRepository(
        FileCardBalanceStore(directory?.let { Path(it, "UPCPocketKit") }),
        CardBalanceClient(platformHttpClient()),
        Clock.System,
    )
}
