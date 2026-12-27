import XCTest
@testable import UPCPocket

@MainActor
final class CommunityAuthTests: XCTestCase {
    func testPoWLeadingZeroBitsAndSolveVerify() async throws {
        XCTAssertEqual(countLeadingZeroBits([0x00, 0x0F]), 12)
        XCTAssertEqual(countLeadingZeroBits([0x80]), 0)
        XCTAssertEqual(countLeadingZeroBits([0x00, 0x00, 0x01]), 23)

        let token = "challenge-token-123"
        let solution = try await solveCommunityPoW(token: token, difficulty: 8, maxIterations: 50_000)
        XCTAssertTrue(verifyCommunityPoWWork(token: token, solution: solution, difficulty: 8))
        XCTAssertFalse(verifyCommunityPoWWork(token: token, solution: "wrong-sol", difficulty: 20))
    }

    func testValidatorsMatchAndroidRules() {
        XCTAssertNil(validateCommunityEmail("alice@s.upc.edu.cn"))
        XCTAssertNil(validateCommunityEmail("bob@upc.edu.cn"))
        XCTAssertNotNil(validateCommunityEmail("alice+tag@s.upc.edu.cn"))
        XCTAssertNotNil(validateCommunityEmail("alice@gmail.com"))
        XCTAssertNotNil(validateCommunityEmail("bad..dot@s.upc.edu.cn"))

        XCTAssertNil(validateCommunityOtpCode("123456"))
        XCTAssertNotNil(validateCommunityOtpCode("12345"))
        XCTAssertNotNil(validateCommunityOtpCode("12a456"))

        XCTAssertNil(validateCommunityNickname("石大"))
        XCTAssertNotNil(validateCommunityNickname("A"))
        XCTAssertNotNil(validateCommunityNickname(String(repeating: "名", count: 17)))

        XCTAssertNil(validateCommunityPassword("StrongPass123"))
        XCTAssertNotNil(validateCommunityPassword("short"))
        XCTAssertNotNil(validateCommunityPassword("        "))
    }

    func testApiClientEnforcesHTTPSAndSendsExpectedHeadersAndPayloads() async throws {
        XCTAssertThrowsError(try CommunityAuthApiClient(baseUrl: "http://dining.upcpocket.cn"))

        var captured: [URLRequest] = []
        let client = try CommunityAuthApiClient(
            baseUrl: "https://dining.example.test",
            transport: { request in
                captured.append(request)
                let path = request.url?.path ?? ""
                let body: String
                switch (request.httpMethod ?? "", path) {
                case ("GET", "/api/v1/meta"):
                    body = #"{"serviceMode":"NORMAL","powDifficulty":4,"allowedEmailDomains":["s.upc.edu.cn","upc.edu.cn"],"smtpAvailable":true}"#
                case ("GET", "/api/v1/challenge"):
                    body = #"{"token":"tok1","difficulty":4}"#
                case ("POST", "/api/v1/auth/send-code"):
                    body = "{}"
                case ("POST", "/api/v1/auth/login"):
                    body = #"{"token":"jwt-1","expiresAt":9999,"user":{"id":"u1","nickname":"小石","accountKind":"STUDENT"}}"#
                case ("PATCH", "/api/v1/auth/profile"):
                    body = #"{"id":"u1","nickname":"新昵称","accountKind":"STUDENT"}"#
                case ("DELETE", "/api/v1/auth/me"):
                    body = "{}"
                default:
                    body = "{}"
                }
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), resp)
            }
        )

        let store = InMemoryCommunityAuthStore()
        let model = CommunityAuthModel(api: client, store: store)
        await model.hydrate()
        XCTAssertEqual(model.meta.powDifficulty, 4)

        let otpResult = await model.sendVerificationCode(email: "alice@s.upc.edu.cn", purpose: .register)
        guard case .success = otpResult else { return XCTFail("sendVerificationCode should succeed") }

        let sendCodeReq = try XCTUnwrap(captured.first { $0.url?.path == "/api/v1/auth/send-code" })
        XCTAssertEqual(sendCodeReq.value(forHTTPHeaderField: "X-PoW-Token"), "tok1")
        XCTAssertNotNil(sendCodeReq.value(forHTTPHeaderField: "X-PoW-Solution"))
        XCTAssertNil(sendCodeReq.value(forHTTPHeaderField: "X-PoW-Challenge"))

        let loginResult = await model.login(email: "alice@s.upc.edu.cn", password: "Password123")
        guard case .success(let loggedIn) = loginResult else { return XCTFail("login should succeed") }
        XCTAssertEqual(loggedIn.accountKind, .student)
        XCTAssertEqual(store.load()?.token, "jwt-1")

        let loginReq = try XCTUnwrap(captured.first { $0.url?.path == "/api/v1/auth/login" })
        let loginBody = try XCTUnwrap(loginReq.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(loginBody.contains(#""deviceLabel":"iOS""#))

        let deleteResult = await model.deleteAccount(password: "Password123")
        guard case .success = deleteResult else { return XCTFail("deleteAccount should succeed") }
        XCTAssertNil(model.user)
        XCTAssertNil(store.load())

        let deleteReq = try XCTUnwrap(captured.first { $0.httpMethod == "DELETE" && $0.url?.path == "/api/v1/auth/me" })
        XCTAssertEqual(deleteReq.value(forHTTPHeaderField: "Authorization"), "Bearer jwt-1")
    }

    func testSessionClearedOnAuthRequiredAndAccountCleanupIsIsolated() async throws {
        let store = InMemoryCommunityAuthStore(
            initial: CommunitySavedSession(
                token: "saved-token",
                expiresAt: 1000,
                user: CommunityUser(id: "u1", nickname: "食客", accountKind: .student)
            )
        )
        let client = try CommunityAuthApiClient(
            baseUrl: "https://dining.example.test",
            transport: { request in
                let data = Data(#"{"error":{"code":"AUTH_REQUIRED","message":"expired"}}"#.utf8)
                let resp = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (data, resp)
            }
        )
        let model = CommunityAuthModel(api: client, store: store)
        model.loadLocalSessionIfNeeded()
        XCTAssertEqual(model.user?.id, "u1")

        let coordinator = AccountCleanupCoordinator(
            signOutChaoxing: {},
            clearCardBalance: {},
            clearGrades: {},
            clearCurriculumTarget: {},
            clearWidgetBridge: {},
            clearCardBalanceWidget: {},
            clearDiagnostics: {}
        )
        try await coordinator.run()
        XCTAssertEqual(model.user?.id, "u1")
        XCTAssertNotNil(store.load())

        _ = await model.refreshMe()
        XCTAssertNil(model.user)
        XCTAssertNil(store.load())
    }
}
