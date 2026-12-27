import XCTest
@testable import UPCPocket

private final class LockedRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    func all() -> [URLRequest] { lock.withLock { requests } }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

@MainActor
final class CourseEvalTests: XCTestCase {
    func testSixDimensionsTicksClampingAndValidation() {
        var valid = SixDimensionsTicks(attendance: 40, grading: 45, effort: 50, workload: 42, approachability: 48, teaching: 49)
        XCTAssertTrue(valid.isValid)
        XCTAssertEqual(valid.toSixDimensions().attendanceStrictness, 4.0)
        XCTAssertEqual(valid.toSixDimensions().effortMatters, 5.0)
        XCTAssertEqual(formatTickScore(47), "4.7")

        valid.attendance = 39
        XCTAssertFalse(valid.isValid)
        XCTAssertEqual(valid.toSixDimensions().attendanceStrictness, 4.0)

        let dims = SixDimensions(attendanceStrictness: 4.15, gradingLeniency: 5.4, effortMatters: 3.1, workloadDifficulty: 4.6, approachability: 4.2, teachingQuality: 4.8)
        let ticks = dims.toTicks()
        XCTAssertEqual(ticks.attendance, 42)
        XCTAssertEqual(ticks.grading, 50)
        XCTAssertEqual(ticks.effort, 40)
    }

    func testNormalizeCourseNameAndGroupOfferingsByCourse() {
        XCTAssertEqual(normalizeCourseName(" 高等数学（A）  "), normalizeCourseName("高等数学(a)"))

        let offerings = [
            EvalOffering(
                id: "o1", teacherId: "t1", courseId: "c1", courseCode: "MATH101",
                courseName: "高等数学（A）", termId: "2024-2", yearTerm: "2024-2025-2",
                isCurrentTerm: false, reviewCount: 3, independentReviewerCount: 3,
                assessmentCounts: ["FINAL_CLOSED": 2, "PROCESS_ONLY": 1]
            ),
            EvalOffering(
                id: "o2", teacherId: "t1", courseId: "c2", courseCode: "MATH101N",
                courseName: "高等数学(a)", termId: "2026-1", yearTerm: "2026-2027-1",
                isCurrentTerm: true, reviewCount: 4, independentReviewerCount: 4,
                assessmentCounts: ["FINAL_CLOSED": 3]
            ),
        ]
        let groups = groupOfferingsByCourse(offerings)
        XCTAssertEqual(groups.count, 1)
        let group = groups[0]
        XCTAssertEqual(group.latestOffering.id, "o2")
        XCTAssertEqual(group.distinctCodes, ["MATH101N", "MATH101"])
        XCTAssertEqual(group.totalReviews, 7)
        XCTAssertEqual(group.maxIndependentReviewers, 4)
        XCTAssertEqual(formatAssessmentSummary(group.aggregatedAssessmentCounts), "期末闭卷 5 · 过程化考核 1")
    }

    func testApiClientHeadersETag304PoWRetryAndPutLike() async throws {
        XCTAssertThrowsError(try CourseEvalApiClient(baseUrl: "http://eval.upcpocket.cn"))

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CourseEvalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let recorder = LockedRequestRecorder()
        let reviewAttempts = LockedCounter()
        let metaAttempts = LockedCounter()
        let api = try CourseEvalApiClient(
            baseUrl: "https://eval.example.test",
            transport: { request in
                recorder.append(request)
                let path = request.url?.path ?? ""
                if path == "/api/v1/meta" {
                    if metaAttempts.next() == 1 {
                        let json = #"{"serviceMode":"NORMAL","ratingVersion":2,"minIndependentReviews":5,"commentsEnabled":false,"autoApproveScoreOnly":true,"powRequired":false,"powDifficulty":4,"catalogVersion":10}"#
                        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"ev-1\""])!
                        return (Data(json.utf8), resp)
                    } else if request.value(forHTTPHeaderField: "If-None-Match") == "\"ev-1\"" {
                        return (Data(), HTTPURLResponse(url: request.url!, statusCode: 304, httpVersion: nil, headerFields: nil)!)
                    }
                }
                if path == "/api/v1/teachers" {
                    let json = #"{"items":[{"id":"t1","name":"张老师","collegeId":"c1","collegeName":"计院","reviewCount":6,"independentReviewerCount":6,"ratingPublic":true,"overallScore":4.7,"hasCurrentTerm":true}],"total":1}"#
                    return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/teachers/t1" {
                    let json = #"{"id":"t1","name":"张老师","collegeId":"c1","collegeName":"计院","reviewCount":6,"independentReviewerCount":6,"ratingPublic":true,"overallScore":4.7,"offerings":[{"id":"o1","teacherId":"t1","courseId":"c1","courseName":"数据结构","termId":"2026-1","yearTerm":"2026-2027-1"}]}"#
                    return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/teachers/t1/reviews" {
                    let json = #"{"items":[{"id":"r1","teacherId":"t1","courseId":"c1","courseName":"数据结构","termId":"2026-1","likeCount":0,"likedByMe":false}],"total":1}"#
                    return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/challenge" {
                    let json = #"{"token":"powtok","difficulty":4}"#
                    return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/reviews", request.httpMethod == "POST" {
                    if reviewAttempts.next() == 1 {
                        let json = #"{"error":{"code":"POW_INVALID","message":"need pow"}}"#
                        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!)
                    }
                    let json = #"{"review":{"id":"rev-new","teacherId":"t1","courseId":"c1","termId":"2026-1","status":"APPROVED"},"message":"ok"}"#
                    return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/reviews/r1/like" {
                    return (Data(#"{"liked":true,"likeCount":1}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if path == "/api/v1/me/reviews" {
                    return (Data(#"{"items":[],"total":0}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        let authStore = InMemoryCommunityAuthStore(
            initial: CommunitySavedSession(
                token: "tok",
                expiresAt: 9999,
                user: CommunityUser(id: "u1", nickname: "同学", accountKind: .student)
            )
        )
        let authClient = try CommunityAuthApiClient(
            baseUrl: "https://dining.example.test",
            transport: { request in
                let body = request.url?.path == "/api/v1/auth/me"
                    ? #"{"id":"u1","nickname":"同学","accountKind":"STUDENT"}"#
                    : #"{"serviceMode":"NORMAL","powDifficulty":4,"smtpAvailable":true}"#
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        let auth = CommunityAuthModel(api: authClient, store: authStore)
        let cache = CourseEvalCacheStore(fileURL: tmpDir.appendingPathComponent("meta.json"))
        let model = CourseEvalModel(api: api, communityAuth: auth, cacheStore: cache)

        await model.activate(skipInitialSearch: true)
        await model.applyExternalSearch(query: "数据结构", courseOnly: true)
        XCTAssertEqual(model.teachers.count, 1)
        let searchReq = try XCTUnwrap(recorder.all().first { $0.url?.path == "/api/v1/teachers" })
        XCTAssertTrue((searchReq.url?.query ?? "").contains("courseOnly=true"))

        await model.activate(forceRefresh: false, skipInitialSearch: true)
        await model.openTeacher("t1")

        let likeRes = await model.toggleLike(reviewId: "r1", currentlyLiked: false)
        guard case .success = likeRes else { return XCTFail("toggleLike should succeed") }
        let likeReq = try XCTUnwrap(recorder.all().first { $0.url?.path == "/api/v1/reviews/r1/like" })
        XCTAssertEqual(likeReq.httpMethod, "PUT")

        let submitRes = await model.submitReview(
            teacherId: "t1",
            courseId: "c1",
            termId: "2026-1",
            editingReviewId: nil,
            ticks: SixDimensionsTicks()
        )
        guard case .success = submitRes else { return XCTFail("submitReview should retry with PoW and succeed") }
        let posts = recorder.all().filter { $0.httpMethod == "POST" && $0.url?.path == "/api/v1/reviews" }
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts[0].value(forHTTPHeaderField: "X-Rating-Version"), "2")
        XCTAssertEqual(posts[1].value(forHTTPHeaderField: "X-PoW-Token"), "powtok")
        XCTAssertNotNil(posts[1].value(forHTTPHeaderField: "X-PoW-Solution"))
    }
}
