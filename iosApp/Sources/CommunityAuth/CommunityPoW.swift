import CryptoKit
import Foundation

enum CommunityPoWError: Error, Equatable, Sendable {
    case invalidDifficulty
    case exhausted
}

/// Counts leading zero bits in a raw byte array.
func countLeadingZeroBits(_ bytes: [UInt8]) -> Int {
    var total = 0
    for byte in bytes {
        if byte == 0 {
            total += 8
        } else {
            total += byte.leadingZeroBitCount
            break
        }
    }
    return total
}

/// Verifies SHA-256("\(token):\(solution)") leading zero bits, matching Go pow.go and Android CommunityPoW.kt.
func verifyCommunityPoWWork(token: String, solution: String, difficulty: Int) -> Bool {
    guard (0...256).contains(difficulty) else { return false }
    let digest = SHA256.hash(data: Data("\(token):\(solution)".utf8))
    return countLeadingZeroBits(Array(digest)) >= difficulty
}

/// Solves a short-lived PoW challenge off the main actor while honoring task cancellation.
func solveCommunityPoW(
    token: String,
    difficulty: Int,
    maxIterations: Int = 2_000_000
) async throws -> String {
    guard (0...28).contains(difficulty) else {
        throw CommunityPoWError.invalidDifficulty
    }
    let prefix = Array("\(token):".utf8)
    return try await Task.detached(priority: .userInitiated) {
        var input = prefix
        for index in 0..<maxIterations {
            if (index & 0x7FF) == 0 {
                try Task.checkCancellation()
            }
            let solution = String(index)
            input.removeSubrange(prefix.count..<input.count)
            input.append(contentsOf: solution.utf8)
            let digest = SHA256.hash(data: input)
            var zeros = 0
            for byte in digest {
                if byte == 0 {
                    zeros += 8
                } else {
                    zeros += byte.leadingZeroBitCount
                    break
                }
            }
            if zeros >= difficulty {
                return solution
            }
        }
        throw CommunityPoWError.exhausted
    }.value
}
