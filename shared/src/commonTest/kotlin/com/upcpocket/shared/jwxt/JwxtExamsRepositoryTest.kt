// JWXT protocol references UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve upstream license when distributing.
package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.timetable.TimetableAuthorization
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import io.ktor.http.content.OutgoingContent
import io.ktor.http.parseQueryString
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.time.Clock

class JwxtExamsRepositoryTest {
    private val entry = "https://cas.upc.edu.cn/cas/login?service=http%3A%2F%2Fjwxt.upc.edu.cn%2Fsso.jsp"
    private val form = """<form method="post"><input type="text" name="username"><input type="password" name="password"><input type="hidden" name="type" value="username_password"><input type="hidden" name="_eventId" value="submit"><input type="hidden" name="execution" value="synthetic"></form>"""
    private val options = """<select name="xnxqid"><option value="t">学期</option></select><select name="xqlb"><option value="c">考试</option></select>"""
    private val emptyTable = """<table id="dataList"><tr><th>课程名称</th><th>考试时间</th></tr><tr><td colspan="2">暂无数据</td></tr></table>"""
    private val gate = TimetableAuthorization { action -> action(); true }

    @Test fun savedLoginRequiresIdentityAndReadsSelectedExamOnly() = runTest {
        val paths = mutableListOf<String>()
        val client = HttpClient(MockEngine { request ->
            paths += "${request.method.value} ${request.url.encodedPath}"
            when (paths.size) {
                1 -> respond("<script>location='$entry'</script>", headers = headersOf(
                    "Strict-Transport-Security" to listOf("max-age=3600"),
                    HttpHeaders.SetCookie to listOf("bootstrap=fixture; Path=/, route=fixture; Path=/"),
                ))
                2 -> respond(form)
                3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-synthetic"))
                4 -> {
                    assertEquals("bootstrap=fixture; route=fixture", request.headers[HttpHeaders.Cookie])
                    respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/xk/LoginToXk?method=login&ticket1=fixture"))
                }
                5 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/framework/xsMainV.htmlx"))
                6 -> respond("<html><a href='/jsxsd/grxx/xsxx'>教务</a></html>", headers = headersOf(HttpHeaders.SetCookie, "session=fixture; Path=/jsxsd"))
                7 -> respond("<table id='xjkpTable'><tr><td>学号</td><td>2026000001</td></tr></table>")
                8 -> respond(options)
                9 -> { assertEquals(HttpMethod.Post, request.method); respond(emptyTable) }
                else -> error("Unexpected request")
            }
        }) { configureSchoolHttp() }
        val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeSavedLogin(login, "2026000001", "fixture", gate).value)
        assertEquals(PocketError.INVALID_INPUT, repo.query(login, "unknown", "c").error)
        assertEquals(JwxtExamStatus.EMPTY, assertNotNull(repo.query(login, "t", "c").value).status)
        assertEquals(9, paths.size)
        assertEquals("POST /jsxsd/xsks/xsksap_list", paths.last())
        client.close()
    }

    @Test fun additionalExamReadsUseSeparateFiltersAndInvalidateOnIdentityChange() = runTest {
        val paths = mutableListOf<String>()
        val client = HttpClient(MockEngine { request ->
            val path = request.url.encodedPath
            paths += path
            assertEquals("https", request.url.protocol.name)
            when (paths.size) {
                1 -> respond("<script>location='$entry'</script>", headers = headersOf("Strict-Transport-Security", "max-age=3600"))
                2 -> respond(form)
                3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-synthetic"))
                4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/xk/LoginToXk?method=login&ticket1=fixture"))
                5 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/framework/xsMainV.htmlx"))
                6 -> respond("<html><a href='/jsxsd/grxx/xsxx'>教务</a></html>", headers = headersOf(HttpHeaders.SetCookie, "session=A; Path=/jsxsd"))
                else -> when (path) {
                    "/jsxsd/grxx/xsxx" -> {
                        val student = if (request.headers[HttpHeaders.Cookie] == "session=B") "2026000002" else "2026000001"
                        respond("<table id='xjkpTable'><tr><td>学号</td><td>$student</td></tr></table>")
                    }
                    "/jsxsd/xsks/xsksap_query" -> respond(options)
                    "/jsxsd/xsks/xsstk_query" -> respond(
                        options.replace("value=\"t\"", "value=\"in-class\"")
                            .replace("value=\"c\"", "value=\"\"").replace(">考试<", ">全部<"),
                    )
                    "/jsxsd/xsks/xsstk_list" -> {
                        assertEquals(HttpMethod.Post, request.method)
                        val payload = parseQueryString((request.body as OutgoingContent.ByteArrayContent).bytes().decodeToString(), decode = true)
                        assertEquals("in-class", payload["xnxqid"])
                        assertEquals("", payload["xqlb"])
                        assertEquals("全部", payload["xqlbmc"])
                        respond("<table id='dataList'><tr><th>课程名称</th><th>考试周次</th><th>考试时间</th></tr></table>")
                    }
                    "/jsxsd/kscj/djkscj_list" -> {
                        assertEquals(HttpMethod.Get, request.method)
                        respond("<table id='dataList'><tr><th>考级课程</th><th>总成绩</th></tr></table>")
                    }
                    "/jsxsd/kscj/hksq_query" -> respond("<select name='xnxqid'><option value=''>全部学期</option></select>")
                    "/jsxsd/kscj/hksq_list" -> {
                        assertEquals(HttpMethod.Post, request.method)
                        val payload = parseQueryString((request.body as OutgoingContent.ByteArrayContent).bytes().decodeToString(), decode = true)
                        assertEquals(setOf("xnxqid", "kch", "iswfmes"), payload.names())
                        assertEquals(setOf(listOf("")), payload.entries().map { it.value }.toSet())
                        respond("<table id='dataList'><tr><th>课程名称</th><th>缓考原因</th><th>审核状态</th></tr></table>")
                    }
                    "/jsxsd/kscj/bkbm_query" -> {
                        assertEquals(HttpMethod.Get, request.method)
                        respond("<p>补考报名</p>", headers = headersOf(HttpHeaders.SetCookie, "session=B; Path=/jsxsd"))
                    }
                    else -> error("Unexpected path: $path")
                }
            }
        }) { configureSchoolHttp() }
        val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
        val login = repo.beginLogin()
        assertEquals(PocketError.AUTH_REQUIRED, repo.queryLevel(login).error)
        assertNotNull(repo.completeSavedLogin(login, "2026000001", "fixture", gate).value)
        assertEquals(8, paths.size)
        assertEquals(PocketError.INVALID_INPUT, repo.queryInClass(login, "t", "c").error)
        assertNotNull(repo.loadInClassOptions(login).value)
        assertEquals(PocketError.INVALID_INPUT, repo.queryInClass(login, "t", "").error)
        assertEquals(JwxtExamStatus.EMPTY, repo.queryInClass(login, "in-class", "").value?.status)
        assertEquals(JwxtExamStatus.EMPTY, repo.queryLevel(login).value?.status)
        assertNotNull(repo.loadDeferredOptions(login).value)
        assertEquals(JwxtExamStatus.EMPTY, repo.queryDeferred(login, "").value?.status)
        assertEquals(PocketError.AUTH_REQUIRED, repo.queryMakeupStatus(login).error)
        assertEquals(listOf("/jsxsd/kscj/bkbm_query", "/jsxsd/grxx/xsxx"), paths.takeLast(2))
        val before = paths.size
        assertEquals(PocketError.AUTH_REQUIRED, repo.queryDeferred(login, "").error)
        assertEquals(before, paths.size)
        client.close()
    }

    @Test fun missingHstsStopsHttpCallbackBeforeBusinessRequest() = runTest {
        var calls = 0
        val client = HttpClient(MockEngine {
            when (++calls) {
                1 -> respond("<script>location='$entry'</script>")
                2 -> respond(form)
                3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-synthetic"))
                else -> error("Unexpected request")
            }
        }) { configureSchoolHttp() }
        val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
        assertEquals(PocketError.PROTOCOL, repo.completeSavedLogin(repo.beginLogin(), "2026000001", "fixture", gate).error)
        assertEquals(3, calls)
        client.close()
    }

    @Test fun challengeAndCancellationDoNotSendPassword() = runTest {
        var calls = 0
        val client = HttpClient(MockEngine { request ->
            calls++
            assertEquals(HttpMethod.Get, request.method)
            if (calls == 1) respond("<script>location='$entry'</script>") else respond("<p>验证码</p>")
        }) { configureSchoolHttp() }
        val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeSavedLogin(repo.beginLogin(), "2026000001", "fixture", gate).error)
        assertEquals(2, calls)
        val next = repo.beginLogin(); next.cancelRequests()
        assertEquals(PocketError.SUPERSEDED, repo.completeSavedLogin(next, "2026000001", "fixture", gate).error)
        assertEquals(2, calls)
        client.close()
    }
    @Test fun bypassedHandoffOrDifferentStudentNeverReadsOptions() = runTest {
        for (scenario in listOf("skip", "different", "missing")) {
            val skip = scenario == "skip"
            var calls = 0
            val client = HttpClient(MockEngine {
                when (++calls) {
                    1 -> respond("<script>location='$entry'</script>", headers = headersOf("Strict-Transport-Security", "max-age=1"))
                    2 -> respond(form)
                    3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-synthetic"))
                    4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, if (skip) "/jsxsd/framework/xsMainV.htmlx" else "/jsxsd/xk/LoginToXk?method=login&ticket1=fixture"))
                    5 -> if (skip) respond("<html><a href='/jsxsd/grxx/xsxx'>教务</a></html>") else respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/framework/xsMainV.htmlx"))
                    6 -> respond("<html><a href='/jsxsd/grxx/xsxx'>教务</a></html>", headers = headersOf(HttpHeaders.SetCookie, "session=fixture; Path=/jsxsd"))
                    7 -> respond(if (scenario == "missing") "<table id='xjkpTable'><tr><td>姓名</td><td>fixture</td></tr></table>" else "<table id='xjkpTable'><tr><td>学号</td><td>2026000002</td></tr></table>")
                    else -> error("Options must not be read")
                }
            }) { configureSchoolHttp() }
            val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
            assertEquals(if (skip) PocketError.PROTOCOL else PocketError.AUTH_REQUIRED, repo.completeSavedLogin(repo.beginLogin(), "2026000001", "fixture", gate).error)
            assertEquals(if (skip) 5 else 7, calls)
            client.close()
        }
    }

    @Test fun cancellationDuringBootstrapStopsFurtherRequests() = runTest {
        val started = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        var calls = 0
        val client = HttpClient(MockEngine {
            calls++; started.complete(Unit); release.await(); respond("<script>location='$entry'</script>")
        }) { configureSchoolHttp() }
        val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
        val login = repo.beginLogin()
        val pending = async { repo.completeSavedLogin(login, "2026000001", "fixture", gate) }
        started.await(); login.cancelRequests(); release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED, pending.await().error)
        assertEquals(1, calls)
        client.close()
    }

    @Test fun businessCookieChangesRequireSameStudentBeforeFurtherUse() = runTest {
        for ((phase, samePerson) in listOf("identity" to false, "options" to false, "exam" to false, "identity" to true, "options" to true, "exam" to true, "renewal" to true)) {
            var calls = 0
            var identityCalls = 0
            var optionCalls = 0
            var examCalls = 0
            var rotated = false
            val client = HttpClient(MockEngine { request ->
                calls++
                when (calls) {
                    1 -> respond("<script>location='$entry'</script>", headers = headersOf("Strict-Transport-Security", "max-age=3600"))
                    2 -> respond(form)
                    3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "http://jwxt.upc.edu.cn/sso.jsp?ticket=ST-synthetic"))
                    4 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/xk/LoginToXk?method=login&ticket1=fixture"))
                    5 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/jsxsd/framework/xsMainV.htmlx"))
                    6 -> respond("<html><a href='/jsxsd/grxx/xsxx'>教务</a></html>", headers = headersOf(HttpHeaders.SetCookie, "session=A; Path=/jsxsd"))
                    else -> when (request.url.encodedPath) {
                        "/jsxsd/grxx/xsxx" -> {
                            identityCalls++
                            val cookie = request.headers[HttpHeaders.Cookie]
                            val id = if (cookie == "session=B" && !samePerson) "2026000002" else "2026000001"
                            val rotateNow = !rotated && phase in listOf("identity", "renewal")
                            if (rotateNow) rotated = true
                            val replacement = if (phase == "renewal") "session=A; Path=/jsxsd; Max-Age=3600" else "session=B; Path=/jsxsd"
                            val body = "<table id='xjkpTable'><tr><td>学号</td><td>$id</td></tr></table>"
                            if (rotateNow) respond(body, headers = headersOf(HttpHeaders.SetCookie, replacement)) else respond(body)
                        }
                        "/jsxsd/xsks/xsksap_query" -> {
                            optionCalls++
                            if (phase == "options" && !rotated) { rotated = true; respond(options, headers = headersOf(HttpHeaders.SetCookie, "session=B; Path=/jsxsd")) }
                            else respond(options)
                        }
                        "/jsxsd/xsks/xsksap_list" -> {
                            examCalls++
                            if (phase == "exam" && !rotated) { rotated = true; respond(emptyTable, headers = headersOf(HttpHeaders.SetCookie, "session=B; Path=/jsxsd")) }
                            else respond(emptyTable)
                        }
                        else -> error("Unexpected endpoint")
                    }
                }
            }) { configureSchoolHttp() }
            val repo = JwxtExamsRepository(SchoolHttp(client), Clock.System)
            val login = repo.beginLogin()
            val completed = repo.completeSavedLogin(login, "2026000001", "fixture", gate)
            if (!samePerson && phase != "exam") {
                assertEquals(PocketError.AUTH_REQUIRED, completed.error, phase)
                assertEquals(if (phase == "identity") 0 else 1, optionCalls)
                assertEquals(0, examCalls)
            } else {
                assertNotNull(completed.value, phase)
                val result = repo.query(login, "t", "c")
                if (!samePerson) {
                    assertEquals(PocketError.AUTH_REQUIRED, result.error)
                    val before = calls
                    assertEquals(PocketError.AUTH_REQUIRED, repo.query(login, "t", "c").error)
                    assertEquals(before, calls)
                } else assertEquals(JwxtExamStatus.EMPTY, result.value?.status, phase)
            }
            assertEquals(if (phase == "renewal") 1 else 2, identityCalls, phase)
            client.close()
        }
    }

}
