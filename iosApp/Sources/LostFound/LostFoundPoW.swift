import CryptoKit
import Foundation

enum LostFoundPoWError: Error, Equatable, Sendable {
    case difficultyOutOfRange(Int)
    case attemptBoundExceeded
}

func lostFoundHasLeadingZeroBits(_ bytes: [UInt8], bits: Int) -> Bool {
    guard bits >= 0 else { return false }
    let fullBytes = bits / 8
    let remBits = bits % 8
    if fullBytes > bytes.count { return false }
    for i in 0..<fullBytes where bytes[i] != 0 {
        return false
    }
    if remBits > 0 {
        if fullBytes >= bytes.count { return false }
        let mask = UInt8((0xFF << (8 - remBits)) & 0xFF)
        if (bytes[fullBytes] & mask) != 0 { return false }
    }
    return true
}

/// Verifies SHA-256("\(token):\(solution)") leading zero bits, matching Go internal/security/pow.go.
func lostFoundVerifyPoWWork(token: String, solution: String, difficulty: Int) -> Bool {
    guard (0...256).contains(difficulty) else { return false }
    var hasher = SHA256()
    hasher.update(data: Data(token.utf8))
    hasher.update(data: Data([UInt8(ascii: ":")]))
    hasher.update(data: Data(solution.utf8))
    let digest = Array(hasher.finalize())
    return lostFoundHasLeadingZeroBits(digest, bits: difficulty)
}

/// Solves a short-lived PoW challenge off the main thread and honors Task cancellation.
func lostFoundSolvePoW(token: String, difficulty: Int, maxAttempts: Int = 100_000_000) async throws -> String {
    guard (0...28).contains(difficulty) else {
        throw LostFoundPoWError.difficultyOutOfRange(difficulty)
    }
    let prefix = Data("\(token):".utf8)
    return try await Task.detached(priority: .userInitiated) {
        var baseHasher = SHA256()
        baseHasher.update(data: prefix)
        var digits = [UInt8]()
        digits.reserveCapacity(12)
        for i in 0..<maxAttempts {
            if (i & 0x7FF) == 0 {
                try Task.checkCancellation()
            }
            digits.removeAll(keepingCapacity: true)
            if i == 0 {
                digits.append(0x30)
            } else {
                var value = i
                while value > 0 {
                    digits.append(UInt8(0x30 + (value % 10)))
                    value /= 10
                }
                digits.reverse()
            }
            var hasher = baseHasher
            hasher.update(data: digits)
            let digest = Array(hasher.finalize())
            if lostFoundHasLeadingZeroBits(digest, bits: difficulty) {
                return String(i)
            }
        }
        throw LostFoundPoWError.attemptBoundExceeded
    }.value
}
