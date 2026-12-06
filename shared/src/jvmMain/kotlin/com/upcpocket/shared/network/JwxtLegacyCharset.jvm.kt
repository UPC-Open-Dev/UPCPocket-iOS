package com.upcpocket.shared.network

import java.nio.ByteBuffer
import java.nio.charset.Charset

internal actual fun decodeJwxtLegacyHtml(bytes: ByteArray, charset: String): String? = runCatching {
    Charset.forName(charset).newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
}.getOrNull()
