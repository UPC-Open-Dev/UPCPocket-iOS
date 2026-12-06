package com.upcpocket.shared.storage

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.io.files.Path
import platform.Foundation.NSFileManager
import platform.Foundation.NSFileProtectionCompleteUntilFirstUserAuthentication
import platform.Foundation.NSFileProtectionKey
import platform.Foundation.NSNumber
import platform.Foundation.NSURL
import platform.Foundation.NSURLIsExcludedFromBackupKey

@OptIn(ExperimentalForeignApi::class)
internal actual fun protectLocalStorageDirectory(path: Path) {
    runCatching {
        val url = NSURL.fileURLWithPath(path.toString(), isDirectory = true)
        url.setResourceValue(NSNumber(bool = true), forKey = NSURLIsExcludedFromBackupKey, error = null)
    }
}

@OptIn(ExperimentalForeignApi::class)
internal actual fun protectLocalStorageFile(path: Path) {
    runCatching {
        val rawPath = path.toString()
        NSFileManager.defaultManager.setAttributes(
            attributes = mapOf(NSFileProtectionKey to NSFileProtectionCompleteUntilFirstUserAuthentication),
            ofItemAtPath = rawPath,
            error = null,
        )
        val url = NSURL.fileURLWithPath(rawPath, isDirectory = false)
        url.setResourceValue(NSNumber(bool = true), forKey = NSURLIsExcludedFromBackupKey, error = null)
    }
}
