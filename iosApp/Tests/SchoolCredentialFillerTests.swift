import XCTest
@testable import UPCPocket

@MainActor
final class SchoolCredentialFillerTests: XCTestCase {
    func testPublicBuildDoesNotAcceptCredentialsOrStartWebLogin() async {
        let filler = SchoolCredentialFiller()
        XCTAssertFalse(filler.canFill)
        let filled = await filler.fill(username: "example", password: "synthetic")
        XCTAssertFalse(filled)

        let login = await SchoolKitService().beginLogin()
        guard case .failure(let issue) = login else { return XCTFail("Unexpected login attempt") }
        XCTAssertEqual(issue, .closedSource)
        XCTAssertTrue(issue.detail.contains("闭源"))
    }
}
