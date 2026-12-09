import XCTest
@testable import UPCPocket

@MainActor final class LibraryAccountTests: XCTestCase {
    func testPublicLibraryLoginDoesNotCreateAnAttempt() async {
        let result = await LibraryKitService().begin()
        guard case .failure(let issue) = result else { return XCTFail("Unexpected login attempt") }
        XCTAssertEqual(issue, .closedSource)
    }

    func testRevokedGateRejectsReadBeforeStarting() async {
        let token = SchoolAccountAuthorizationToken()
        token.invalidate()
        var entered = false
        do {
            _ = try await token.authorizedRead { entered = true; return 1 }
            XCTFail("失效令牌不应启动请求")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(entered)
    }

    func testRevocationCancelsRegisteredReadAndDiscardsLateValue() async {
        let token = SchoolAccountAuthorizationToken()
        let state = ReadCancellationState()
        let task = Task { @MainActor in
            try await token.authorizedRead {
                state.entered = true
                do { try await Task.sleep(for: .seconds(60)) }
                catch { state.cancelled = true }
                return 1 // Simulates a transport that returns despite cancellation.
            }
        }
        while !state.entered { await Task.yield() }
        token.invalidate()
        do { _ = try await task.value; XCTFail("撤销后不得接纳迟到结果") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(state.cancelled)
    }

    func testParentCancellationPropagatesToRegisteredRead() async {
        let token = SchoolAccountAuthorizationToken()
        let state = ReadCancellationState()
        let task = Task { @MainActor in
            try await token.authorizedRead {
                state.entered = true
                do { try await Task.sleep(for: .seconds(60)) }
                catch { state.cancelled = true; throw error }
                return 1
            }
        }
        while !state.entered { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; XCTFail("取消后不得接纳结果") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(state.cancelled)
    }

}

@MainActor private final class ReadCancellationState {
    var entered = false
    var cancelled = false
}
