import XCTest
@testable import UPCPocket

final class PowerPortalTests: XCTestCase {
    func testSchoolAndWeChatAuthorizeOverHTTPS() {
        XCTAssertEqual(PowerPortal.entry.absoluteString, "https://dfcz.upc.edu.cn/ShiYou/Default.aspx")
        XCTAssertTrue(PowerPortal.allows(PowerPortal.entry))
        XCTAssertTrue(PowerPortal.allows(URL(string: "https://open.weixin.qq.com/connect/oauth2/authorize")!))
    }

    func testRejectsOtherHostsSchemesPortsAndEmbeddedCredentials() throws {
        let rejected = [
            "http://dfcz.upc.edu.cn/ShiYou/Default.aspx",
            "https://dfcz.upc.edu.cn.example.org/",
            "https://dfcz.upc.edu.cn@example.org/",
            "https://user@dfcz.upc.edu.cn/",
            "https://dfcz.upc.edu.cn:8443/",
            "weixin://example",
        ]
        for input in rejected {
            XCTAssertFalse(PowerPortal.allows(try XCTUnwrap(URL(string: input))), input)
        }
    }
}
