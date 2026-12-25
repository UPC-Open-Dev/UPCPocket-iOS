import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import UPCPocket

private actor RequestRecorder {
    private(set) var requests: [URLRequest] = []
    func append(_ request: URLRequest) { requests.append(request) }
}

private final class GateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        await withCheckedContinuation { cont in
            lock.lock()
            if released {
                lock.unlock()
                cont.resume()
            } else {
                continuation = cont
                lock.unlock()
            }
        }
    }

    func release() {
        lock.lock()
        released = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }
}

private final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) { self.value = value }

    func get() -> T { lock.withLock { value } }
    func set(_ next: T) { lock.withLock { value = next } }
}

final class LostFoundTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LostFoundTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func httpResponse(url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    // MARK: - Validation & Formatting

    func testLostPostRequiresContact() {
        let err = lostFoundValidateCreateDraft(
            LostFoundCreateDraft(
                type: .lost,
                campus: .tangdaowan,
                category: .campusCard,
                title: "丢失校园卡",
                location: "南教 101",
                pickupLocation: "服务台"
            )
        )
        XCTAssertNotNil(err)
    }

    func testFoundPostAllowsPickupLocationWithoutContact() {
        let err = lostFoundValidateCreateDraft(
            LostFoundCreateDraft(
                type: .found,
                campus: .guzhenkou,
                category: .keys,
                title: "捡到一串钥匙",
                location: "图书馆门口",
                pickupLocation: "图书馆二楼服务台"
            )
        )
        XCTAssertNil(err)
    }

    func testFoundPostRejectsMissingBothContactAndPickupLocation() {
        let err = lostFoundValidateCreateDraft(
            LostFoundCreateDraft(
                type: .found,
                campus: .guzhenkou,
                category: .other,
                title: "捡到水杯",
                location: "食堂门口"
            )
        )
        XCTAssertNotNil(err)
    }

    func testChineseRuneBoundsAndControlCharacters() {
        XCTAssertNil(
            lostFoundValidateCreateDraft(
                LostFoundCreateDraft(
                    type: .lost,
                    campus: .tangdaowan,
                    category: .books,
                    title: String(repeating: "卡", count: 60),
                    description: "第一行\r\n第二行\t补充",
                    location: "操场",
                    contact: "vx1234"
                )
            )
        )
        XCTAssertNotNil(
            lostFoundValidateCreateDraft(
                LostFoundCreateDraft(
                    type: .lost,
                    campus: .tangdaowan,
                    category: .books,
                    title: String(repeating: "卡", count: 61),
                    location: "操场",
                    contact: "vx1234"
                )
            )
        )
        XCTAssertNotNil(
            lostFoundValidateCreateDraft(
                LostFoundCreateDraft(
                    type: .lost,
                    campus: .tangdaowan,
                    category: .keys,
                    title: "钥匙\n换行",
                    location: "宿舍",
                    contact: "vx1234"
                )
            )
        )
    }

    func testRemainingDaysAndShortTimeFormatting() {
        let now: Int64 = 1_700_000_000
        XCTAssertEqual(lostFoundFormatRemainingDays(expiresAtSec: now, nowSec: now), "已过期")
        XCTAssertEqual(lostFoundFormatRemainingDays(expiresAtSec: now + 5 * 3600, nowSec: now), "剩 5 小时")
        XCTAssertEqual(lostFoundFormatRemainingDays(expiresAtSec: now + 7 * 86400, nowSec: now), "剩 7 天")
        XCTAssertEqual(lostFoundFormatShortTime(0), "")
        // 2023-11-14 22:13:20 UTC == 2023-11-15 06:13 Asia/Shanghai
        XCTAssertEqual(lostFoundFormatShortTime(now), "11-15 06:13")
    }

    // MARK: - PoW

    func testLeadingZeroBitBoundaries() {
        XCTAssertTrue(lostFoundHasLeadingZeroBits([0x00, 0x7F], bits: 9))
        XCTAssertFalse(lostFoundHasLeadingZeroBits([0x00, 0x80], bits: 9))
        XCTAssertTrue(lostFoundHasLeadingZeroBits([0x00, 0x00, 0x0F], bits: 20))
        XCTAssertFalse(lostFoundHasLeadingZeroBits([0x00, 0x00, 0x10], bits: 20))
    }

    func testSolvePoWProducesValidSolutionVerifiedBySHA256() async throws {
        let token = "eyJjIjoiMTIzIn0.abcdef"
        let sol = try await lostFoundSolvePoW(token: token, difficulty: 10)
        XCTAssertTrue(lostFoundVerifyPoWWork(token: token, solution: sol, difficulty: 10))
        XCTAssertFalse(lostFoundVerifyPoWWork(token: token, solution: "wrong-\(sol)", difficulty: 12))
    }

    // MARK: - Local Store

    func testLocalStorePersistsSyncsResolvesDeletesAndRecoversCorruptFile() async throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("my-posts-v1.json")
        let now: Int64 = 1_700_000_000
        let store = LostFoundLocalStore(fileURL: file)

        let rec1 = LostFoundMyPostRecord(
            id: "00000000-0000-4000-8000-000000000001",
            manageToken: "tok1",
            type: .lost,
            campus: .tangdaowan,
            category: .campusCard,
            title: "校园卡",
            status: .published,
            createdAt: now,
            expiresAt: now + 7 * 86400
        )
        let expired = LostFoundMyPostRecord(
            id: "00000000-0000-4000-8000-000000000002",
            manageToken: "tok2",
            type: .lost,
            campus: .tangdaowan,
            category: .campusCard,
            title: "旧校园卡",
            status: .published,
            createdAt: now - 100,
            expiresAt: now - 10
        )
        _ = await store.saveNew(expired, nowSec: now - 100)
        let active = await store.saveNew(rec1, nowSec: now)
        XCTAssertEqual(active.map(\.id), [rec1.id])

        let backupFlag = try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(backupFlag, true)

        let synced = await store.syncStatuses(
            [LostFoundMyPostStatusItem(id: rec1.id, status: .foldedByReports, expiresAt: rec1.expiresAt, reportCount: 3)],
            nowSec: now
        )
        XCTAssertEqual(synced.first?.status, .foldedByReports)
        XCTAssertEqual(synced.first?.reportCount, 3)

        let resolved = await store.markResolved(postId: rec1.id, nowSec: now)
        XCTAssertEqual(resolved.first?.status, .resolved)

        let afterExpireSync = await store.syncStatuses(
            [LostFoundMyPostStatusItem(id: rec1.id, status: .expired)],
            nowSec: now
        )
        XCTAssertTrue(afterExpireSync.isEmpty)

        _ = await store.saveNew(rec1, nowSec: now)
        let afterDelete = await store.remove(postId: rec1.id, nowSec: now)
        XCTAssertTrue(afterDelete.isEmpty)

        try Data("{not-valid-json".utf8).write(to: file)
        let recovered = await store.loadActive(nowSec: now)
        XCTAssertTrue(recovered.isEmpty)
    }

    // MARK: - API Client

    func testApiClientRejectsPlaintextHTTPOutsideTestFlag() {
        XCTAssertThrowsError(try LostFoundApiClient(baseUrl: "http://lostfound.upcpocket.cn"))
        XCTAssertNoThrow(try LostFoundApiClient(baseUrl: "http://127.0.0.1:8080", allowInsecureForTests: true))
    }

    func testApiClientSendsMultipartHeadersParsesErrorsAndOmitemptyJSON() async throws {
        let recorder = RequestRecorder()
        let base = "https://lostfound.upcpocket.cn"
        let api = try LostFoundApiClient(baseUrl: base) { request in
            await recorder.append(request)
            let url = request.url!
            if request.httpMethod == "POST", url.path == "/api/v1/posts" {
                let json = """
                {"id":"11111111-1111-4111-8111-111111111111","status":"PENDING_REVIEW","createdAt":100,"expiresAt":200,"manageToken":"mtok"}
                """
                return (Data(json.utf8), self.httpResponse(url: url, status: 201))
            }
            if request.httpMethod == "DELETE" {
                let json = """
                {"error":{"code":"INVALID_MANAGE_TOKEN","message":"凭证无效"},"retryAfterSeconds":30}
                """
                return (Data(json.utf8), self.httpResponse(url: url, status: 403))
            }
            if request.httpMethod == "GET", url.path == "/api/v1/posts" {
                let json = """
                {"items":[{"id":"p1","type":"FOUND","campus":"GUZHENKOU","category":"KEYS","title":"钥匙","location":"图书馆","createdAt":100,"expiresAt":200}]}
                """
                return (Data(json.utf8), self.httpResponse(url: url, status: 200))
            }
            return (Data(), self.httpResponse(url: url, status: 404))
        }

        let created = await api.createPost(
            draft: LostFoundCreateDraft(
                type: .found,
                campus: .guzhenkou,
                category: .keys,
                title: "捡到钥匙",
                location: "图书馆",
                pickupLocation: "一楼服务台",
                images: [CompressedUploadImage(id: "1", data: Data([0xFF, 0xD8, 0xFF]), mimeType: "image/jpeg", fileName: "item_1.jpg", width: 10, height: 10)]
            ),
            challengeToken: "chal-tok",
            powSolution: "42"
        )
        guard case .success(let createdVal) = created else {
            return XCTFail("Expected success from createPost")
        }
        XCTAssertEqual(createdVal.status, .pendingReview)
        XCTAssertEqual(createdVal.notice, "")

        let deleted = await api.deletePost(postId: "11111111-1111-4111-8111-111111111111", manageToken: "bad-tok")
        guard case .failure(let fail) = deleted else {
            return XCTFail("Expected failure from deletePost")
        }
        XCTAssertEqual(fail.code, .invalidManageToken)
        XCTAssertEqual(fail.retryAfterSeconds, 30)

        let feed = await api.listPosts()
        guard case .success(let page) = feed else {
            return XCTFail("Expected omitempty feed to decode cleanly")
        }
        XCTAssertEqual(page.nextCursor, "")
        XCTAssertEqual(page.items.first?.description, "")
        XCTAssertEqual(page.items.first?.thumbnailUrl, "")
        XCTAssertEqual(page.items.first?.imageCount, 0)

        let recorded = await recorder.requests
        XCTAssertEqual(recorded[0].value(forHTTPHeaderField: "X-PoW-Challenge"), "chal-tok")
        XCTAssertEqual(recorded[0].value(forHTTPHeaderField: "X-PoW-Solution"), "42")
        let bodyString = String(decoding: recorded[0].httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(bodyString.contains("item_1.jpg"))
        XCTAssertTrue(bodyString.contains("一楼服务台"))
        XCTAssertEqual(recorded[1].value(forHTTPHeaderField: "X-Manage-Token"), "bad-tok")

        XCTAssertNil(api.resolveImageUrl("https://evil.example/x.jpg"))
        XCTAssertNil(api.resolveImageUrl("/api/v1/images/../admin"))
        XCTAssertEqual(
            api.resolveImageUrl("/api/v1/images/abc?size=thumb")?.absoluteString,
            "\(base)/api/v1/images/abc?size=thumb"
        )
    }

    // MARK: - Model

    @MainActor
    func testModelDistinguishesErrorsFromEmptyPersistsTokenAndHandlesFoldAndDelete() async throws {
        let dir = try makeTempDir()
        let postID = "22222222-2222-4222-8222-222222222222"
        let now: Int64 = 1_700_000_000
        let listMode = LockedBox("ERROR")

        let api = try LostFoundApiClient { request in
            let url = request.url!
            let path = url.path
            let (code, body): (Int, String) = {
                if path == "/api/v1/meta" {
                    return (200, #"{"serviceMode":"TEXT_ONLY","imagesAllowed":false,"maxImages":3,"powDifficulty":8,"retentionDays":7}"#)
                }
                if path == "/api/v1/challenge" {
                    return (200, "{\"challengeId\":\"c1\",\"nonce\":\"n1\",\"difficulty\":1,\"issuedAt\":\(now),\"expiresAt\":\(now + 120),\"signature\":\"s\",\"token\":\"tok-1\"}")
                }
                if path == "/api/v1/posts", request.httpMethod == "GET" {
                    switch listMode.get() {
                    case "ERROR":
                        return (503, #"{"error":{"code":"SERVICE_READ_ONLY","message":"维护中"}}"#)
                    case "EMPTY":
                        return (200, #"{"items":[],"nextCursor":""}"#)
                    default:
                        return (200, "{\"items\":[{\"id\":\"\(postID)\",\"type\":\"LOST\",\"campus\":\"GUZHENKOU\",\"category\":\"KEYS\",\"title\":\"丢钥匙\",\"location\":\"操场\",\"createdAt\":\(now),\"expiresAt\":\(now + 86400)}],\"nextCursor\":\"\"}")
                    }
                }
                if path == "/api/v1/posts", request.httpMethod == "POST" {
                    return (201, "{\"id\":\"\(postID)\",\"status\":\"PUBLISHED\",\"createdAt\":\(now),\"expiresAt\":\(now + 7 * 86400),\"manageToken\":\"m-secret\",\"notice\":\"已发布\"}")
                }
                if path.hasSuffix("/reports"), request.httpMethod == "POST" {
                    return (200, #"{"accepted":true,"folded":true}"#)
                }
                if request.httpMethod == "DELETE" {
                    return (200, #"{"deleted":true}"#)
                }
                return (404, #"{"error":{"code":"POST_NOT_FOUND","message":"not found"}}"#)
            }()
            return (Data(body.utf8), self.httpResponse(url: url, status: code))
        }

        let store = LostFoundLocalStore(fileURL: dir.appendingPathComponent("my.json"))
        let model = LostFoundModel(
            api: api,
            localStore: store,
            initialCampus: { .guzhenkou },
            nowEpochSec: { now }
        )

        await model.openIfNeeded()
        XCTAssertEqual(model.feedState, .error)
        XCTAssertEqual(model.selectedCampus, .guzhenkou)
        XCTAssertEqual(model.meta.serviceMode, .textOnly)

        listMode.set("EMPTY")
        await model.refresh()
        XCTAssertEqual(model.feedState, .ready)
        XCTAssertTrue(model.items.isEmpty)

        listMode.set("ONE")
        let submit = await model.submitPost(
            LostFoundCreateDraft(
                type: .lost,
                campus: .guzhenkou,
                category: .keys,
                title: "丢钥匙",
                location: "操场",
                contact: "vx1234"
            )
        )
        guard case .success = submit else { return XCTFail("Expected submit success") }
        XCTAssertEqual(model.myPosts.count, 1)
        XCTAssertEqual(model.items.count, 1)

        let report = await model.submitReport(postId: postID, reason: .spam, note: "spam")
        guard case .success(let reportVal) = report, reportVal.folded else {
            return XCTFail("Expected folded report")
        }
        XCTAssertTrue(model.items.isEmpty)

        let deletion = await model.deleteMyPost(postId: postID)
        guard case .success = deletion else { return XCTFail("Expected delete success") }
        XCTAssertTrue(model.myPosts.isEmpty)
    }

    @MainActor
    func testModelIgnoresStaleFilterResponse() async throws {
        let dir = try makeTempDir()
        let slowGate = GateBox()
        let api = try LostFoundApiClient { request in
            let url = request.url!
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let typeParam = components?.queryItems?.first(where: { $0.name == "type" })?.value
            if typeParam == "LOST" {
                await slowGate.wait()
                let json = #"{"items":[{"id":"stale","type":"LOST","campus":"TANGDAOWAN","category":"KEYS","title":"旧响应","location":"A","createdAt":100,"expiresAt":200}],"nextCursor":""}"#
                return (Data(json.utf8), self.httpResponse(url: url, status: 200))
            }
            let json = #"{"items":[{"id":"fresh","type":"FOUND","campus":"TANGDAOWAN","category":"KEYS","title":"新响应","location":"B","createdAt":100,"expiresAt":200}],"nextCursor":""}"#
            return (Data(json.utf8), self.httpResponse(url: url, status: 200))
        }
        let model = LostFoundModel(api: api, localStore: LostFoundLocalStore(fileURL: dir.appendingPathComponent("m.json")))
        let firstTask = Task { await model.setTypeFilter(.lost) }
        await Task.yield()
        await model.setTypeFilter(.found)
        slowGate.release()
        await firstTask.value
        XCTAssertEqual(model.selectedType, .found)
        XCTAssertEqual(model.items.map(\.id), ["fresh"])
    }

    // MARK: - Image Processor & Loader

    func testImageProcessorCompressesAndStripsGPSMetadata() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1800, height: 900))
        let baseImage = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1800, height: 900))
        }
        let cgImage = try XCTUnwrap(baseImage.cgImage)
        let mutableData = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil))
        let gpsProps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 35.94,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 120.17,
            kCGImagePropertyGPSLongitudeRef: "E",
        ]
        CGImageDestinationAddImage(dest, cgImage, [kCGImagePropertyGPSDictionary: gpsProps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let result = await LostFoundImageProcessor.compress(data: mutableData as Data, index: 0)
        guard case .success(let compressed) = result else {
            return XCTFail("Expected compression success")
        }
        XCTAssertEqual(compressed.mimeType, "image/jpeg")
        XCTAssertEqual(compressed.fileName, "item_1.jpg")
        XCTAssertLessThanOrEqual(max(compressed.width, compressed.height), LostFoundImageProcessor.primaryMaxEdgePx)
        XCTAssertLessThanOrEqual(compressed.data.count, LostFoundImageProcessor.hardMaxBytes)
        XCTAssertTrue(compressed.data.starts(with: [0xFF, 0xD8, 0xFF]))

        let outputSource = try XCTUnwrap(CGImageSourceCreateWithData(compressed.data as CFData, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(outputSource, 0, nil) as? [CFString: Any]
        XCTAssertNil(props?[kCGImagePropertyGPSDictionary])
    }

    func testImageLoaderCachesOnDiskAndRejectsExternalURLs() async throws {
        let dir = try makeTempDir()
        let imageData = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let hits = LockedBox(0)
        let api = try LostFoundApiClient { request in
            hits.set(hits.get() + 1)
            return (imageData, self.httpResponse(url: request.url!, status: 200))
        }
        let loader = LostFoundImageLoader(apiClient: api, cacheDirectory: dir)

        let external = await loader.load(relativePath: "https://evil.example/img.jpg", maxEdgePx: 120)
        XCTAssertNil(external)
        XCTAssertEqual(hits.get(), 0)

        let first = await loader.load(relativePath: "/api/v1/images/abc?size=thumb", maxEdgePx: 120)
        XCTAssertNotNil(first)
        XCTAssertEqual(hits.get(), 1)

        let second = await loader.load(relativePath: "/api/v1/images/abc?size=thumb", maxEdgePx: 120)
        XCTAssertNotNil(second)
        XCTAssertEqual(hits.get(), 1)

        // New loader pointing at same disk cache reuses cached file without refetching.
        let secondLoader = LostFoundImageLoader(apiClient: api, cacheDirectory: dir)
        let fromDisk = await secondLoader.load(relativePath: "/api/v1/images/abc?size=thumb", maxEdgePx: 120)
        XCTAssertNotNil(fromDisk)
        XCTAssertEqual(hits.get(), 1)
    }
}
