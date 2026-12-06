package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketFailure
import kotlinx.coroutines.withTimeoutOrNull

private val fixedAssets = setOf(
    "/cas/js/jquery.min.js", "/cas/js/bootstrap.min.js", "/cas/js/crypto-js.js",
    "/cas/js/ase.js", "/cas/js/verify.js", "/cas/css/bootstrap.min.css",
    "/cas/css/index.css", "/cas/css/slideCaptcha.css", "/cas/css/verify.css",
    "/cas/cas/js/init.js",
)
private val initAsset = Regex("/cas/cas/js/init\\.js\\?t=[0-9]{13}")

internal fun isTimetableAssetPath(path: String): Boolean = path in fixedAssets - "/cas/cas/js/init.js" || initAsset.matches(path)
private fun assetKey(path: String): String = if (initAsset.matches(path)) "/cas/cas/js/init.js" else path

// SHA-256 of the independently sampled raw UTF-8 responses for the fixed profile.
private val approvedAssetDigests = mapOf(
    "/cas/js/jquery.min.js" to "0c124f2e4f940b12e9e258ff5a517e734d28af61ec8316005cd3574d0ccd78f3",
    "/cas/js/bootstrap.min.js" to "9ee2fcff6709e4d0d24b09ca0fc56aade12b4961ed9c43fd13b03248bfb57afe",
    "/cas/js/crypto-js.js" to "c6826494432163d74fd27e78ad011a13d55e4670441cd49fc9f1e52a4afd28d9",
    "/cas/js/ase.js" to "b1851a6f99105b4ce29c87b3bc6c4fb0e700036c407c489961d619dd2a7e0a7d",
    "/cas/js/verify.js" to "a80778c628532ba34380adf03c11dabdd31ddfce8d5cc3f661bc0d5d4d22f6bc",
    "/cas/css/bootstrap.min.css" to "6d92dfc1700fd38cd130ad818e23bc8aef697f815b2ea5face2b5dfad22f2e11",
    "/cas/css/index.css" to "e7d369747c40da2f7a4de965b788c364c737b8d0664999c4f14d7c487862a08a",
    "/cas/css/slideCaptcha.css" to "67eea7b5c0885812c31daa2356f0bfcc9b8dcbe12ee482ef4050b6ed59e59a33",
    "/cas/css/verify.css" to "f52b0b9f3231fdafe51fbd3e07d867e137a476380a22b7cb1b516ff435019235",
    "/cas/cas/js/init.js" to "355a5a4aee02886f9f142a90fd5c8f1b0381611e3b9aa37ae629a11c1dd10afd",
)

internal suspend fun verifyTimetableCasAssets(
    paths: List<String>,
    fetch: suspend (String) -> String,
    digests: Map<String, String> = approvedAssetDigests,
): Boolean {
    if (paths.size != fixedAssets.size || paths.any { !isTimetableAssetPath(it) } ||
        paths.map(::assetKey).toSet() != fixedAssets || digests.keys != fixedAssets ||
        digests.values.any { !it.matches(Regex("[0-9a-f]{64}")) }
    ) return false
    return withTimeoutOrNull(12_000) {
        try {
            paths.all { path -> sha256Text(fetch(path)) == digests[assetKey(path)] }
        } catch (_: PocketFailure) {
            false
        }
    } ?: false
}
