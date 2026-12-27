import XCTest
@testable import UPCPocket

@MainActor
final class DiningTests: XCTestCase {
    func testMediaURLValidationRejectsTraversalAndForeignPrefixes() throws {
        let client = try DiningApiClient(baseUrl: "https://dining.upcpocket.cn")
        XCTAssertNotNil(client.resolveMediaUrl("/api/v1/catalog/photos/abc.jpg"))
        XCTAssertNotNil(client.resolveMediaUrl("/api/v1/review-images/def.jpg"))
        XCTAssertNil(client.resolveMediaUrl("/api/v1/images/other.jpg"))
        XCTAssertNil(client.resolveMediaUrl("/api/v1/catalog/photos/../secret"))
        XCTAssertNil(client.resolveMediaUrl("/api/v1/review-images/a\\b"))
        XCTAssertNil(client.resolveMediaUrl("https://evil.example/api/v1/catalog/photos/x.jpg"))
    }

    func testReviewValidationAndScoreDistributionDecoding() throws {
        let valid = DiningReviewDraft(tasteScore: 5, valueScore: 4, speedScore: 4, content: "很好吃，推荐大家来", spentYuanText: "16.5")
        let validResult = validateDiningReviewDraft(valid)
        XCTAssertNil(validResult.error)
        XCTAssertEqual(validResult.spentYuan, 16.5)

        let badContent = DiningReviewDraft(tasteScore: 5, valueScore: 4, speedScore: 4, content: "太短")
        XCTAssertNotNil(validateDiningReviewDraft(badContent).error)

        let badPrice = DiningReviewDraft(tasteScore: 5, valueScore: 4, speedScore: 4, content: "味道不错，价格异常", spentYuanText: "999")
        XCTAssertNotNil(validateDiningReviewDraft(badPrice).error)

        let detailJSON = #"""
        {
          "id": "st1",
          "shortName": "自选快餐",
          "scoreDistribution": {"5": 12, "4": 3, "1": 0}
        }
        """#
        let decoded = try JSONDecoder().decode(DiningStallDetail.self, from: Data(detailJSON.utf8))
        XCTAssertEqual(decoded.scoreDistribution, [5: 12, 4: 3, 1: 0])
    }

    func testCatalogETag304OfflineCacheLikeMethodAndSummaryUpdate() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiningTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        var captured: [URLRequest] = []
        var catalogCallCount = 0
        let api = try DiningApiClient(
            baseUrl: "https://dining.example.test",
            transport: { request in
                captured.append(request)
                let path = request.url?.path ?? ""
                if path == "/api/v1/catalog" {
                    catalogCallCount += 1
                    if catalogCallCount == 1 {
                        let json = #"""
                        {
                          "version": "v1",
                          "campuses": [],
                          "canteens": [{"id":"zhushan","campusId":"tdw","name":"竹山餐厅"}],
                          "floors": [{"id":"f2","canteenId":"zhushan","code":"2F","title":"二楼","topType":"self","layout":{"sections":[]}}],
                          "stalls": [{"id":"st1","floorId":"f2","shortName":"麻辣烫","code":"A1","reviewCount":0}]
                        }
                        """#
                        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"etag-1\""])!
                        return (Data(json.utf8), resp)
                    } else if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-1\"" {
                        let resp = HTTPURLResponse(url: request.url!, statusCode: 304, httpVersion: nil, headerFields: nil)!
                        return (Data(), resp)
                    }
                }
                if path == "/api/v1/meta" {
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(#"{"serviceMode":"NORMAL","maxImages":3,"imagesAllowed":true}"#.utf8), resp)
                }
                if path == "/api/v1/stalls/st1" {
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(#"{"id":"st1","shortName":"麻辣烫","reviewCount":1,"avgScore":4.7,"scoreDistribution":{"5":1}}"#.utf8), resp)
                }
                if path == "/api/v1/stalls/st1/reviews", request.httpMethod == "GET" {
                    let json = #"{"items":[{"id":"r1","stallId":"st1","tasteScore":5,"valueScore":4,"speedScore":5,"overallScore":4.7,"content":"汤底很香推荐","likeCount":0,"likedByMe":false}],"nextCursor":""}"#
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(json.utf8), resp)
                }
                if path == "/api/v1/stalls/st1/reviews", request.httpMethod == "POST" {
                    let json = #"{"review":{"id":"r2","stallId":"st1","tasteScore":5,"valueScore":5,"speedScore":5,"overallScore":5.0,"content":"非常好吃的档口"},"stallSummary":{"id":"st1","avgScore":4.9,"reviewCount":2,"updatedAt":123},"message":"已发布"}"#
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(json.utf8), resp)
                }
                if path == "/api/v1/reviews/r1/like" {
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(#"{"liked":true,"likeCount":1}"#.utf8), resp)
                }
                if path == "/api/v1/me/favorites" {
                    let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(#"{"stallIds":["remote-fav"]}"#.utf8), resp)
                }
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data("{}".utf8), resp)
            }
        )
        let authStore = InMemoryCommunityAuthStore(
            initial: CommunitySavedSession(
                token: "tok",
                expiresAt: 9999,
                user: CommunityUser(id: "u1", nickname: "食客", accountKind: .student)
            )
        )
        let authClient = try CommunityAuthApiClient(
            baseUrl: "https://dining.example.test",
            transport: { request in
                let path = request.url?.path ?? ""
                let body = path == "/api/v1/auth/me"
                    ? #"{"id":"u1","nickname":"食客","accountKind":"STUDENT"}"#
                    : #"{"serviceMode":"NORMAL","powDifficulty":4,"smtpAvailable":true}"#
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), resp)
            }
        )
        let auth = CommunityAuthModel(api: authClient, store: authStore)
        let favStore = DiningFavoritesStore(fileURL: tmpDir.appendingPathComponent("favs.json"))
        favStore.save(["local-fav"])
        let cacheStore = DiningCatalogCacheStore(fileURL: tmpDir.appendingPathComponent("cache.json"))

        let model = DiningModel(api: api, communityAuth: auth, favoritesStore: favStore, catalogCacheStore: cacheStore)
        await model.activate()
        XCTAssertEqual(model.catalog?.stalls.first?.shortName, "麻辣烫")
        XCTAssertEqual(model.favoriteStallIds, ["local-fav", "remote-fav"])

        await model.refreshCatalog()
        XCTAssertFalse(model.isUsingCachedCatalog)
        XCTAssertNil(model.errorMessage)

        await model.openStall("st1")
        let likeRes = await model.toggleLike(reviewId: "r1", currentlyLiked: false)
        guard case .success(let like) = likeRes else { return XCTFail("toggleLike should succeed") }
        XCTAssertTrue(like.liked)
        let likeReq = try XCTUnwrap(captured.first { $0.url?.path == "/api/v1/reviews/r1/like" })
        XCTAssertEqual(likeReq.httpMethod, "POST")

        let writeRes = await model.submitReview(
            stallId: "st1",
            editingReviewId: nil,
            draft: DiningReviewDraft(tasteScore: 5, valueScore: 5, speedScore: 5, content: "非常好吃的档口"),
            images: []
        )
        guard case .success = writeRes else { return XCTFail("submitReview should succeed") }
        XCTAssertEqual(model.catalog?.stalls.first?.reviewCount, 2)
        XCTAssertEqual(model.catalog?.stalls.first?.avgScore, 4.9)

        let postReq = try XCTUnwrap(captured.first { $0.httpMethod == "POST" && $0.url?.path == "/api/v1/stalls/st1/reviews" })
        XCTAssertTrue((postReq.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("multipart/form-data"))
    }
}
