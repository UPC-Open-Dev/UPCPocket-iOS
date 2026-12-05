package com.upcpocket.shared.estation

import com.upcpocket.shared.PocketError
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class EStationRepositoryTest {
    @Test fun catalogSearchAndGuideAreScoped() = runTest {
        val requests = mutableListOf<String>()
        val engine = MockEngine { request ->
            assertEquals(HttpMethod.Get, request.method)
            assertEquals("service.upc.edu.cn", request.url.host)
            assertEquals(null, request.headers[HttpHeaders.Authorization])
            assertEquals(null, request.headers[HttpHeaders.Cookie])
            requests.add(request.url.encodedPath + "?" + request.url.encodedQuery)
            val body = if (request.url.encodedPath.endsWith("list")) """{"e":0,"d":{"list":[{"id":1,"name":"目录","is_folder":1},{"id":2,"name":"合成事项","departName":"测试部门","type":1},{"id":2,"name":"另一个事项","departName":"测试部门"}]}}"""
            else """{"e":0,"d":{"id":2,"name":"合成事项","explain":"<p>说明</p><script>secret</script> https://example.invalid/path?token=secret","detailed_information":[{"field":"person","label":"个人","value":"secret"},{"field":"doc","label":"材料","value":"材料一"}],"forms":[],"start_node":[]}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }
        val repo = EStationRepository(EStationHttp(HttpClient(engine)))
        val catalog = assertNotNull(repo.loadCatalog().value)
        val page = assertNotNull(catalog.search("合成 测试", 1).value)
        assertEquals(1, page.total)
        val item = page.items.single()
        assertEquals(1, item.rowKey)
        assertTrue(item.idAmbiguous)
        assertEquals(PocketError.INVALID_INPUT, repo.loadGuide(catalog, 0).error)
        assertEquals(1, requests.size)
        val guide = assertNotNull(repo.loadGuide(catalog, item.rowKey).value)
        assertFalse(guide.summaryText.contains("secret"))
        assertEquals(1, guide.materials.size)
        assertTrue(guide.selectionMayBeAmbiguous)
        assertEquals("/api/apps/detail?id=2&userview=1", requests.last())
        assertEquals("https://service.upc.edu.cn/", repo.officialPortalUrl)
    }
    @Test fun emptyAndInvalidInputs() = runTest {
        var calls = 0
        val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
            calls++
            respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.ContentType,"application/json"))
        })))
        val catalog = assertNotNull(repo.loadCatalog().value)
        assertTrue(assertNotNull(catalog.search("", 1).value).pageInRange)
        assertFalse(assertNotNull(catalog.search("", 2).value).pageInRange)
        assertEquals(PocketError.INVALID_INPUT, catalog.search("", 51).error)
        assertEquals(PocketError.INVALID_INPUT, repo.loadGuide(catalog, -1).error)
        assertEquals(1, calls)
    }
    @Test fun mismatchedGuideAndMalformedCatalogFail() = runTest {
        var calls = 0
        val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
            calls++
            val body = when (calls) { 1 -> """{"e":0,"d":{"list":[{"id":7,"name":"事项"}]}}"""; 2 -> """{"e":0,"d":{"id":8,"name":"事项"}}"""; else -> """{"e":0,"d":{"list":[{"id":0,"name":"事项"}]}}""" }
            respond(body, headers = headersOf(HttpHeaders.ContentType,"application/json"))
        })))
        val catalog = assertNotNull(repo.loadCatalog().value)
        assertEquals(PocketError.PROTOCOL, repo.loadGuide(catalog, 0).error)
        assertEquals(PocketError.PROTOCOL, repo.loadCatalog().error)
    }
    @Test fun httpFailuresAndEncodings() = runTest {
        suspend fun result(status: HttpStatusCode, mime: String, encoding: String? = null, location: String? = null, body: String = "{}", length: String? = null): Pair<PocketError?, Int> {
            var calls = 0
            val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
                calls++
                val headers = io.ktor.http.Headers.build {
                    append(HttpHeaders.ContentType, mime)
                    if (encoding != null) append(HttpHeaders.ContentEncoding, encoding)
                    if (location != null) append(HttpHeaders.Location, location)
                    if (length != null) append(HttpHeaders.ContentLength, length)
                }
                respond(body, status, headers)
            }) { followRedirects = false }))
            return repo.loadCatalog().error to calls
        }
        assertEquals(PocketError.PROTOCOL, result(HttpStatusCode.OK, "text/notjson").first)
        assertEquals(PocketError.PROTOCOL, result(HttpStatusCode.OK, "application/json", "gzip").first)
        assertEquals(PocketError.RESPONSE_TOO_LARGE, result(HttpStatusCode.OK, "application/json", length = "2097153").first)
        assertEquals(PocketError.RESPONSE_TOO_LARGE, result(HttpStatusCode.OK, "application/json", body = "x".repeat(2097153)).first)
        assertEquals(PocketError.AUTH_REQUIRED, result(HttpStatusCode.Found, "text/html", location = "https://cas.upc.edu.cn/cas/login").first)
        assertEquals(PocketError.AUTH_REQUIRED, result(HttpStatusCode.Found, "text/html", location = "/site/login/cas-login").first)
        assertEquals(PocketError.UPSTREAM to 1, result(HttpStatusCode.Found, "text/html", location = "https://example.invalid/"))
        assertEquals(PocketError.AUTH_REQUIRED, result(HttpStatusCode.OK, "application/json", body = """{"e":30000}""").first)
    }

    @Test fun boundedTextAndHostValidation() = runTest {
        var calls = 0
        val engine = MockEngine {
            calls++
            val body = if (calls == 1) """{"e":0,"d":{"list":[{"id":9,"name":"<b>测试</b>","departName":"<script>hidden</script>部门"}]}}"""
            else """{"e":0,"d":{"id":9,"name":"测试","explain":"${"a".repeat(17000)}","url_pc":"relative.example/path","type":4,"jump_type":1}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }
        val repo = EStationRepository(EStationHttp(HttpClient(engine)))
        val catalog = assertNotNull(repo.loadCatalog().value)
        val row = assertNotNull(catalog.search("测试 部门", 1).value).items.single()
        assertEquals("测试", row.name)
        assertEquals("部门", row.department)
        val guide = assertNotNull(repo.loadGuide(catalog, row.rowKey).value)
        assertEquals(null, guide.externalHost)
        assertTrue(guide.summaryTruncated)
        assertEquals(8000, guide.summaryText.length)
    }

    @Test fun rejectsInvalidUtf8AndUnsafeHosts() = runTest {
        val invalid = EStationRepository(EStationHttp(HttpClient(MockEngine {
            respond(byteArrayOf(0xc3.toByte(), 0x28), headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })))
        assertEquals(PocketError.PROTOCOL, invalid.loadCatalog().error)
        for (url in listOf("//example.invalid/a", "https://user@example.invalid/a", "https://@example.invalid/a")) {
            var calls = 0
            val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
                calls++
                val body = if (calls == 1) """{"e":0,"d":{"list":[{"id":1,"name":"事"}]}}"""
                else """{"e":0,"d":{"id":1,"name":"事","url_pc":"$url","type":4,"jump_type":1,"explain":"<script>秘密</script><broken ${"<".repeat(18000)}"}}"""
                respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            })))
            val catalog = assertNotNull(repo.loadCatalog().value)
            val guide = assertNotNull(repo.loadGuide(catalog, 0).value)
            assertEquals(null, guide.externalHost)
            assertFalse(guide.summaryText.contains("秘密"))
            assertTrue(guide.summaryTruncated)
        }
    }

    @Test fun relativeAttachmentQueryAndFragmentAreHidden() = runTest {
        var calls = 0
        val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
            calls++
            val body = if (calls == 1) """{"e":0,"d":{"list":[{"id":12,"name":"公开事项"}]}}"""
            else """{"e":0,"d":{"id":12,"name":"公开事项","explain":"说明前 /api/attachments?private=synthetic-value&amp;doc=synthetic-doc 说明后 /files#synthetic-fragment 结束","handle_place":"服务大厅","detailed_information":[{"field":"doc","label":"证明","value":"材料前 /api/attachments?private=synthetic-material&amp;doc=synthetic-file 材料后 /files#synthetic-piece 完成"}]}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })))
        val catalog = assertNotNull(repo.loadCatalog().value)
        val guide = assertNotNull(repo.loadGuide(catalog, 0).value)
        assertEquals("说明前 [附件链接已隐藏] 说明后 [附件链接已隐藏] 结束", guide.summaryText)
        assertEquals("材料前 [附件链接已隐藏] 材料后 [附件链接已隐藏] 完成", guide.materials.single().value)
        assertEquals("证明", guide.materials.single().label)
        assertEquals("服务大厅", guide.handlingPlace)
        assertFalse(guide.summaryText.contains("synthetic"))
        assertFalse(guide.materials.single().value.contains("synthetic"))
    }

    @Test fun jsonSubtypeMustBeValidAndMayContainJson() = runTest {
        suspend fun load(contentType: String?): PocketError? {
            val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
                val headers = io.ktor.http.Headers.build {
                    if (contentType != null) append(HttpHeaders.ContentType, contentType)
                }
                respond("""{"e":0,"d":{"list":[]}}""", headers = headers)
            })))
            return repo.loadCatalog().error
        }
        assertEquals(null, load("application/X-JSON; charset=utf-8"))
        assertEquals(PocketError.PROTOCOL, load("text/html"))
        assertEquals(PocketError.PROTOCOL, load("application /x-json"))
        assertEquals(PocketError.PROTOCOL, load(null))
    }

    @Test fun malformedUrlsRemainWithinResultBoundary() = runTest {
        var calls = 0
        val repo = EStationRepository(EStationHttp(HttpClient(MockEngine {
            calls++
            val body = if (calls == 1) {
                """{"e":0,"d":{"list":[{"id":1,"name":"事项","type":4,"jump_type":1,"url_pc":"https://example.invalid:notaport/path"}]}}"""
            } else {
                """{"e":0,"d":{"id":1,"name":"事项","type":4,"jump_type":1,"url_pc":"https://example.invalid:notaport/path"}}"""
            }
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })))
        val catalog = assertNotNull(repo.loadCatalog().value)
        val item = assertNotNull(catalog.search("", 1).value).items.single()
        assertEquals(EStationAccess.GUIDE_ONLY, item.access)
        val guide = assertNotNull(repo.loadGuide(catalog, item.rowKey).value)
        assertEquals(null, guide.externalHost)
        assertEquals(EStationAccess.GUIDE_ONLY, guide.access)
        var redirects = 0
        val redirectRepo = EStationRepository(EStationHttp(HttpClient(MockEngine {
            redirects++
            respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://cas.upc.edu.cn:notaport/cas/login"))
        }) { followRedirects = false }))
        assertEquals(PocketError.UPSTREAM, redirectRepo.loadCatalog().error)
        assertEquals(1, redirects)
    }

}
