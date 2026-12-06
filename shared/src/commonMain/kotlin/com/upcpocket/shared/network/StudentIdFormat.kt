package com.upcpocket.shared.network

/** Student ID format rules matching Android's `StudentIdFormat`. */
internal object StudentIdFormat {
    private const val MIN_LENGTH = 8
    private const val MAX_LENGTH = 16

    fun isValid(value: String): Boolean = when {
        value.length in MIN_LENGTH..MAX_LENGTH && hasAsciiDigitsFrom(value, 0) -> true
        value.length == 9 && (value[0] == 'S' || value[0] == 'Z' || value[0] == 'M' || value[0] == 'B') ->
            hasAsciiDigitsFrom(value, 1)
        value.length == 10 && value.startsWith("BZ") -> hasAsciiDigitsFrom(value, 2)
        value.length == 11 && value.startsWith("TS") -> hasAsciiDigitsFrom(value, 2)
        value.length == 12 && value.startsWith("BY") -> hasAsciiDigitsFrom(value, 2)
        else -> false
    }

    private fun hasAsciiDigitsFrom(value: String, startIndex: Int): Boolean =
        (startIndex until value.length).all { value[it] in '0'..'9' }
}
