package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.configureSchoolHttp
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
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Clock

class PowerProtocolTest {
    private class MemoryStore : PowerStore {
        var record: PowerRecord? = null
        override suspend fun read() = record
        override suspend fun write(record: PowerRecord) { this.record = record }
        override suspend fun clear() { record = null }
    }

    private val formHtml = """
        <form id="form1" method="post">
          <input type="hidden" name="__VIEWSTATE" value="vs1" />
          <input type="hidden" name="__VIEWSTATEGENERATOR" value="gen1" />
          <input type="hidden" name="__EVENTVALIDATION" value="ev1" />
          <select name="lou">
            <option selected="selected" value="1号楼">1号楼</option>
            <option value="2号楼">2号楼</option>
          </select>
        </form>
    """.trimIndent()

    @Test fun parsesFormBuildingsAndExactRoomReading() = runTest {
        val engine = MockEngine { req ->
            when (req.method) {
                HttpMethod.Get -> respond(formHtml)
                HttpMethod.Post -> respond(
                    """
                    <form id="form1">
                      <table id="yongdianGrid">
                        <tr><td><span>当前剩余电量:</span></td><td>17.34度</td><td>SYS01</td><td>101</td></tr>
                      </table>
                    </form>
                    """.trimIndent(),
                )
                else -> error("unexpected method")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val store = MemoryStore()
            val repo = PowerRepository(store, Clock.System, TangdaowanPowerClient(client))
            val buildings = repo.fetchBuildings().value
            assertEquals(listOf("1号楼", "2号楼"), buildings)

            val query = assertNotNull(repo.queryTangdaowan("1号楼", "101").value)
            val reading = assertNotNull(query.reading)
            assertEquals("17.34", reading.kwh)
            assertEquals("101", reading.room)
            assertTrue(query.candidates.isEmpty())

            val cached = repo.cached().value
            assertNotNull(cached)
            assertEquals("17.34", cached.kwh)
            assertFalse(cached.isManual)
        } finally { client.close(); engine.close() }
    }

    @Test fun ambiguousFuzzyMatchDoesNotOverwriteSavedReading() = runTest {
        val engine = MockEngine { req ->
            when (req.method) {
                HttpMethod.Get -> respond(formHtml)
                HttpMethod.Post -> respond(
                    """
                    <form id="form1">
                      <table id="yongdianGrid">
                        <tr><td><span>当前剩余电量:</span></td><td>55.00度</td><td>SYS99</td><td>1101</td></tr>
                      </table>
                      <table id="yonghuGridView">
                        <tr><td>系统编号</td><td>楼号</td><td>房间号</td></tr>
                        <tr><td>SYS99</td><td>1号楼</td><td>1101</td></tr>
                        <tr><td>SYS88</td><td>1号楼</td><td>2101</td></tr>
                      </table>
                    </form>
                    """.trimIndent(),
                )
                else -> error("unexpected")
            }
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val store = MemoryStore()
            val repo = PowerRepository(store, Clock.System, TangdaowanPowerClient(client))
            repo.save("1号楼", "202", "8.50")

            val result = repo.queryTangdaowan("1号楼", "101").value
            assertNotNull(result)
            assertNull(result.reading)
            assertEquals(listOf("1101", "2101"), result.candidates.map { it.room })
            assertEquals("8.50", repo.cached().value?.kwh)
            assertTrue(repo.cached().value?.isManual == true)
        } finally { client.close(); engine.close() }
    }

    @Test fun wechatRedirectReturnsAuthRequired() = runTest {
        val engine = MockEngine {
            respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://open.weixin.qq.com/connect/oauth2/authorize"))
        }
        val client = HttpClient(engine) { configureSchoolHttp() }
        try {
            val repo = PowerRepository(MemoryStore(), Clock.System, TangdaowanPowerClient(client))
            assertEquals(PocketError.AUTH_REQUIRED, repo.fetchBuildings().error)
            assertEquals(PocketError.AUTH_REQUIRED, repo.queryTangdaowan("1号楼", "101").error)
        } finally { client.close(); engine.close() }
    }

    @Test fun roomNotFoundReturnsCacheMissingAndMalformedFormReturnsProtocol() {
        assertEquals(PocketError.PROTOCOL, runCatching { ElectricityProtocol.parseForm("<html>broken</html>") }.let {
            (it.exceptionOrNull() as? com.upcpocket.shared.PocketFailure)?.error
        })
        assertEquals(PocketError.CACHE_MISSING, runCatching { ElectricityProtocol.parseResult("<form id=\"form1\"></form>", "101") }.let {
            (it.exceptionOrNull() as? com.upcpocket.shared.PocketFailure)?.error
        })
    }

    @Test fun guzhenkouUrlValidatesStudentIdFormats() {
        val repo = PowerRepository(MemoryStore(), Clock.System)
        assertEquals("http://shny.upc.edu.cn/ydd/sydxPay/payMobile?openId=12345678", repo.guzhenkouUrl("12345678"))
        assertEquals("http://shny.upc.edu.cn/ydd/sydxPay/payMobile?openId=bz99999999", repo.guzhenkouUrl("bz99999999"))
        listOf("", "123", "ABC", " ", "12&x=3", "１２３").forEach { bad ->
            assertNull(repo.guzhenkouUrl(bad))
        }
    }
}
