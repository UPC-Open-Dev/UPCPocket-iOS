package com.upcpocket.shared.network

import kotlinx.cinterop.ByteVar
import kotlinx.cinterop.CPointerVar
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.alloc
import kotlinx.cinterop.memScoped
import kotlinx.cinterop.ptr
import kotlinx.cinterop.usePinned
import kotlinx.cinterop.value
import platform.iconv.iconv
import platform.iconv.iconv_close
import platform.iconv.iconv_open
import platform.posix.size_tVar

@OptIn(ExperimentalForeignApi::class)
internal actual fun decodeJwxtLegacyHtml(bytes: ByteArray, charset: String): String? {
    if (bytes.isEmpty()) return ""
    val converter = iconv_open("UTF-8", charset) ?: return null
    if (converter.rawValue.toLong() == -1L) return null
    try {
        // UTF-8 needs at most three output bytes per input byte for these legacy encodings.
        val output = ByteArray(bytes.size * 3)
        return memScoped {
            val inputPointer = alloc<CPointerVar<ByteVar>>()
            val outputPointer = alloc<CPointerVar<ByteVar>>()
            val inputRemaining = alloc<size_tVar>().apply { value = bytes.size.toULong() }
            val outputRemaining = alloc<size_tVar>().apply { value = output.size.toULong() }
            val result = bytes.usePinned { input ->
                output.usePinned { target ->
                    inputPointer.value = input.addressOf(0)
                    outputPointer.value = target.addressOf(0)
                    iconv(converter, inputPointer.ptr, inputRemaining.ptr, outputPointer.ptr, outputRemaining.ptr)
                }
            }
            if (result == ULong.MAX_VALUE || inputRemaining.value != 0uL) null
            else output.decodeToString(endIndex = output.size - outputRemaining.value.toInt(), throwOnInvalidSequence = true)
        }
    } finally {
        iconv_close(converter)
    }
}
