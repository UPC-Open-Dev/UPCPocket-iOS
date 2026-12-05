package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.withSchoolMock
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockEngineConfig
import kotlinx.coroutines.test.StandardTestDispatcher
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest
import io.ktor.http.headersOf
import kotlin.test.assertNotNull
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class TimetableCasAssetsTest {
    private val paths = listOf(
        "/cas/js/jquery.min.js", "/cas/js/bootstrap.min.js", "/cas/js/crypto-js.js",
        "/cas/js/ase.js", "/cas/js/verify.js", "/cas/cas/js/init.js?t=1234567890123",
        "/cas/css/bootstrap.min.css", "/cas/css/index.css", "/cas/css/slideCaptcha.css", "/cas/css/verify.css",
    )
    private fun key(path: String) = path.substringBefore('?')

    @Test fun exactSyntheticAssetsAndChangedContent() = runTest {
        val digests = paths.associate { key(it) to sha256Text("fixture:${key(it)}") }
        val fetch: suspend (String) -> String = { "fixture:${key(it)}" }
        assertTrue(verifyTimetableCasAssets(paths, fetch, digests))
        assertFalse(verifyTimetableCasAssets(paths, { if (it == paths[0]) "changed" else fetch(it) }, digests))
        var fetched = 0
        assertFalse(verifyTimetableCasAssets(paths, { fetched++; fetch(it) }))
        assertEquals(1, fetched) // synthetic content differs from the sampled production digest
        assertFalse(verifyTimetableCasAssets(paths.dropLast(1) + "https://fixture.invalid/a.js", fetch, digests))
        assertFalse(verifyTimetableCasAssets(paths.dropLast(1) + paths.first(), fetch, digests))
        assertFalse(verifyTimetableCasAssets(paths.map { it.replace("1234567890123", "123") }, fetch, digests))
    }

    @Test fun anonymousFetchRejectsRedirectAndWrongTarget() = runTest {
        var count = 0
        withSchoolMock(handler = { request ->
            count++
            assertEquals(HttpMethod.Get, request.method)
            assertEquals("https", request.url.protocol.name)
            assertEquals("cas.upc.edu.cn", request.url.host)
            assertEquals(null, request.headers[HttpHeaders.Cookie])
            assertEquals(null, request.headers[HttpHeaders.Authorization])
            respond("", HttpStatusCode.Found)
        }) { http ->
            try {
                http.requestTimetableAsset(paths.first())
                error("redirect must fail")
            } catch (failure: PocketFailure) {
                assertEquals(PocketError.AUTH_REQUIRED, failure.error)
            }
            try {
                http.requestTimetableAsset("/cas/js/other.js")
                error("unknown path must fail")
            } catch (failure: PocketFailure) {
                assertEquals(PocketError.AUTH_REQUIRED, failure.error)
            }
            assertEquals(1, count)
        }
    }
    @Test fun authenticationChecksAssetsBeforeOnePasswordPost() = runTest {
        val digests = paths.associate { key(it) to sha256Text("fixture:${key(it)}") }
        for (scenario in listOf("changed", "redirect", "timeout", "success")) {
            var postCount = 0
            var assetCount = 0
            val engine = MockEngine(MockEngineConfig().apply {
                dispatcher = StandardTestDispatcher(testScheduler)
                addHandler { request ->
                when {
                    request.url.host == "cas.upc.edu.cn" && request.url.encodedPath == "/cas/login" && request.method == HttpMethod.Get ->
                        respond("synthetic page", headers = headersOf(HttpHeaders.SetCookie, "cas=fixture; Path=/cas"))
                    request.url.host == "cas.upc.edu.cn" && request.url.encodedPath == "/cas/login" -> {
                        postCount++
                        assertEquals(HttpMethod.Post, request.method)
                        respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://app.upc.edu.cn/a_upc/api/cas/login?ticket=ST-fixture"))
                    }
                    request.url.host == "cas.upc.edu.cn" -> {
                        assetCount++
                        assertEquals(HttpMethod.Get, request.method)
                        assertEquals(null, request.headers[HttpHeaders.Cookie])
                        assertEquals(null, request.headers[HttpHeaders.Authorization])
                        when (scenario) {
                            "changed" -> respond("changed")
                            "redirect" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://fixture.invalid/"))
                            "timeout" -> { delay(13_000); respond("late") }
                            else -> respond("fixture:${request.url.encodedPath}")
                        }
                    }
                    request.url.host == "app.upc.edu.cn" -> respond("", headers = headersOf(HttpHeaders.SetCookie, "app=fixture; Path=/"))
                    else -> error("Unexpected host")
                }
                }
            })
            val client = HttpClient(engine) { configureSchoolHttp() }
            val http = SchoolHttp(client)
            try {
                try {
                    val result = http.authenticateTimetable(
                        TimetableLogin(), "fixture-user", "fixture-password", { 0 }, {}, { action -> action() },
                        parseForm = { _, page -> TimetablePasswordForm(page, "fixture", "登录", paths) },
                        verifyAssets = { requested, fetch -> verifyTimetableCasAssets(requested, fetch, digests) },
                    )
                    assertEquals("success", scenario)
                    assertNotNull(result)
                    assertEquals(10, assetCount)
                    assertEquals(1, postCount)
                } catch (failure: PocketFailure) {
                    assertEquals(PocketError.AUTH_REQUIRED, failure.error)
                    assertTrue(scenario != "success")
                    assertEquals(1, assetCount, scenario)
                    assertEquals(0, postCount)
                }
            } finally {
                client.close()
                engine.close()
            }
        }
    }

}
