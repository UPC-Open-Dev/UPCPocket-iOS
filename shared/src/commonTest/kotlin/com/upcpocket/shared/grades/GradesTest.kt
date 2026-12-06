package com.upcpocket.shared.grades

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.network.CasService
import com.upcpocket.shared.network.configureSchoolHttp
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.*
import kotlinx.coroutines.async
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlin.test.*
import kotlin.time.Clock

class GradesTest {
    private val landing = "https://app.upc.edu.cn/site/score/index"
    private val cookie = listOf(GradesWebCookie("session", "fixture", "app.upc.edu.cn", "/", Long.MAX_VALUE))
    private val index = """{"e":0,"d":{"params":{"year":"fixture","xq":"1"},"terms":[{"year":"fixture","term":"1"},{"year":"fixture","term":"2"},{"year":"fixture","term":"3"}]}}"""
    @Test fun partialResultsAndStatistics() = runTest {
        val requests = mutableListOf<String>()
        val engine = MockEngine { req ->
            requests.add("${req.method.value} ${req.url.encodedPath}")
            val body = when (requests.size) {
                1 -> index
                2 -> """{"e":0,"d":{"list":[{"kcmc":"A","kccj":90,"xf":"3","kclx":"必修"},{"kcmc":"B","kccj":"良好","xf":"1","kclx":"选修"},{"kcmc":"C","kccj":50,"xf":"2","kclx":"必修"},{"kcmc":"D","kccj":null,"kclx":null}]}}"""
                3 -> """{"e":10013}"""
                else -> error("unexpected request")
            }
            respond(body, headers = headersOf(HttpHeaders.ContentType,"application/json"))
        }
        val repo = GradesRepository(GradesHttp(HttpClient(engine)),Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login,landing,cookie).value)
        val report = assertNotNull(repo.syncTerms(login).value)
        assertEquals(listOf(GradesTermState.LOADED,GradesTermState.FAILED,GradesTermState.NOT_REQUESTED),report.terms.map { it.state })
        assertEquals(PocketError.AUTH_REQUIRED,report.terms[1].error)
        val selected = report.select(null,null,null,null,false)
        assertEquals(3,selected.summary.includedCount); assertEquals(1,selected.summary.pendingCount)
        assertEquals(4.0,selected.summary.earnedCredits); assertEquals(6.0,selected.summary.attemptedCredits)
        assertEquals(455.0/6,selected.summary.weightedAverage!!,0.00001)
        assertEquals(3,requests.size)
        assertEquals(PocketError.SUPERSEDED,repo.syncTerms(login).error)
    }
    @Test fun loginRedirectEndsFurtherTermsAndPreservesEarlierResults() = runTest {
        for (location in listOf(CasService.GRADES.loginUrl, "https://cas.upc.edu.cn/cas/login")) {
            var calls = 0
            val engine = MockEngine { request ->
                when (++calls) {
                    1 -> respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
                    2 -> respond("""{"e":0,"d":{"list":[]}}""")
                    3 -> {
                        assertEquals(HttpMethod.Post, request.method)
                        respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, location))
                    }
                    else -> error("Expired session must not send another request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = GradesRepository(GradesHttp(client), Clock.System)
                val login = repo.beginLogin()
                assertNotNull(repo.completeLogin(login, landing, cookie).value)
                val report = assertNotNull(repo.syncTerms(login).value)
                assertEquals(listOf(GradesTermState.LOADED, GradesTermState.FAILED, GradesTermState.NOT_REQUESTED), report.terms.map { it.state })
                assertEquals(PocketError.AUTH_REQUIRED, report.terms[1].error)
                assertEquals(3, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun unknownLoginRedirectIsNotClassifiedOrFollowed() = runTest {
        for (location in listOf("https://cas.upc.edu.cn/cas/login?unexpected=1", "https://fixture.invalid/cas/login", "https://cas.upc.edu.cn:444/cas/login")) {
            var calls = 0
            val engine = MockEngine { request ->
                assertEquals("app.upc.edu.cn", request.url.host)
                when (++calls) {
                    1 -> respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
                    2 -> respond("""{"e":0,"d":{"list":[]}}""")
                    3 -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, location))
                    4 -> respond("""{"e":0,"d":{"list":[]}}""")
                    else -> error("Unexpected request")
                }
            }
            val client = HttpClient(engine) { configureSchoolHttp() }
            try {
                val repo = GradesRepository(GradesHttp(client), Clock.System)
                val login = repo.beginLogin()
                assertNotNull(repo.completeLogin(login, landing, cookie).value)
                val report = assertNotNull(repo.syncTerms(login).value)
                assertEquals(PocketError.UPSTREAM, report.terms[1].error)
                assertEquals(listOf(GradesTermState.LOADED, GradesTermState.FAILED, GradesTermState.LOADED), report.terms.map { it.state })
                assertEquals(4, calls)
            } finally { client.close(); engine.close() }
        }
    }

    @Test fun lateIndexIsSuperseded() = runTest {
        val started = CompletableDeferred<Unit>(); val release = CompletableDeferred<Unit>()
        val repo = GradesRepository(GradesHttp(HttpClient(MockEngine { started.complete(Unit); release.await(); respond(index,headers = headersOf(HttpHeaders.ContentType,"application/json")) })),Clock.System)
        val first = repo.beginLogin(); val pending = async { repo.completeLogin(first,landing,cookie) }
        started.await(); val second = repo.beginLogin(); repo.end(first); release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED,pending.await().error)
        assertTrue(second.isLandingPage(landing)); assertFalse(second.isLandingPage("https://app.upc.edu.cn/site/score/index?ticket=x"))
    }
    @Test fun malformedIndexAndCookieScope() = runTest {
        var calls = 0
        val repo = GradesRepository(GradesHttp(HttpClient(MockEngine { calls++; respond("""{"e":0,"d":{"terms":[{"year":"x","term":"1"},{"year":"x","term":"1"}]}}""",headers = headersOf(HttpHeaders.ContentType,"application/json")) })),Clock.System)
        val a = repo.beginLogin(); assertEquals(PocketError.AUTH_REQUIRED,repo.completeLogin(a,landing,listOf(GradesWebCookie("x","v","evil.example","/",Long.MAX_VALUE))).error); assertEquals(0,calls)
        val b = repo.beginLogin(); assertEquals(PocketError.PROTOCOL,repo.completeLogin(b,landing,cookie).error); assertEquals(1,calls)
    }
    @Test fun lateBatchAndTextPlain() = runTest {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val engine = MockEngine {
            calls++
            if (calls == 1) respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            else {
                started.complete(Unit)
                release.await()
                respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.ContentType, "text/plain"))
            }
        }
        val repo = GradesRepository(GradesHttp(HttpClient(engine)), Clock.System)
        val first = repo.beginLogin()
        assertNotNull(repo.completeLogin(first, landing, cookie).value)
        val pending = async { repo.syncTerms(first) }
        started.await()
        val second = repo.beginLogin()
        repo.end(first)
        release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED, pending.await().error)
        assertEquals(PocketError.AUTH_REQUIRED, repo.syncTerms(second).error)
        assertEquals(2, calls)
    }

    @Test fun navigationAndExtremeNumbers() = runTest {
        val login = GradesRepository(GradesHttp(HttpClient(MockEngine { error("no request") })), Clock.System).beginLogin()
        val cas = "https://cas.upc.edu.cn/cas/login"
        assertTrue(login.allowsNavigation(cas))
        assertFalse(login.allowsNavigation("$cas?service=bad&service=bad"))
        assertFalse(login.allowsNavigation("https://app.upc.edu.cn/a_upc/api/cas/login?ticket=a&ticket=b&redirect=https%3A%2F%2Fapp.upc.edu.cn%2Fsite%2Fscore%2Findex"))
        assertFalse(login.allowsNavigation("https://app.upc.edu.cn.evil.example/site/score/index"))
        val term = GradesTerm("x", "1")
        val rows = listOf(
            GradesCourse(term, 0, "a", "100", "1e308", "必修课", null, null, null),
            GradesCourse(term, 1, "b", "0", "1e308", "未知", null, null, null),
            GradesCourse(term, 2, "c", "bad", "1e-999", "选修", null, null, null),
        )
        val report = GradesReport(GradesIndex(listOf(term), term), listOf(GradesTermResult(term, GradesTermState.LOADED, rows, null, 1)))
        val summary = report.select(null, null, null, null, false).summary
        assertEquals(50.0, summary.weightedAverage)
        assertTrue(summary.attemptedCredits.isFinite())
        assertTrue(summary.requiredPending)
        assertEquals(1, summary.pendingCount)
    }

    @Test fun dataAcceptsJsonWithTextPlain() = runTest {
        var calls = 0
        val engine = MockEngine {
            calls++
            if (calls == 1) respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            else respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.ContentType, "text/plain"))
        }
        val repo = GradesRepository(GradesHttp(HttpClient(engine)), Clock.System)
        val login = repo.beginLogin()
        assertTrue(login.allowsNavigation(login.loginUrl))
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        assertTrue(assertNotNull(repo.syncTerms(login).value).terms.all { it.state == GradesTermState.LOADED })
    }

    @Test fun cancelledHandoffReleasesBusyAndWrongPathsAreRejected() = runTest {
        val started = CompletableDeferred<Unit>()
        var calls = 0
        val repo = GradesRepository(GradesHttp(HttpClient(MockEngine {
            calls++
            started.complete(Unit)
            CompletableDeferred<Unit>().await()
            respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })), Clock.System)
        val invalid = repo.beginLogin()
        val wrong = listOf(GradesWebCookie("x", "v", "app.upc.edu.cn", "/score/wap/default/get-index-extra", Long.MAX_VALUE))
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(invalid, landing, wrong).error)
        assertEquals(0, calls)
        val current = repo.beginLogin()
        val job = async { repo.completeLogin(current, landing, cookie) }
        started.await()
        job.cancel()
        try { job.await() } catch (_: kotlinx.coroutines.CancellationException) { }
        assertEquals(PocketError.AUTH_REQUIRED, repo.syncTerms(current).error)
        repo.end(current)
        assertEquals(PocketError.SUPERSEDED, repo.syncTerms(current).error)
    }

    @Test fun trimmedNatureIsUsedForStatisticsAndFiltering() = runTest {
        var calls = 0
        val engine = MockEngine {
            calls++
            val body = if (calls == 1) """{"e":0,"d":{"terms":[{"year":"fixture","term":"1"}]}}""" else """{"e":0,"d":{"list":[{"kcmc":"required","kccj":"90","xf":"3","kclx":" 必修 "},{"kcmc":"elective","kccj":"80","xf":"1","kclx":" 选修 "},{"kcmc":"unknown","kccj":"70","xf":"1","kclx":"   "}]}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }
        val repo = GradesRepository(GradesHttp(HttpClient(engine)), Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        val report = assertNotNull(repo.syncTerms(login).value)
        val first = report.terms.first().rows
        assertEquals(listOf("必修", "选修", null), first.map { it.nature })
        val selected = report.select("fixture", "1", null, null, false)
        assertEquals(90.0, selected.summary.requiredAverage)
        assertEquals(4.0, selected.summary.requiredGpa)
        assertTrue(selected.summary.requiredPending)
        assertEquals("unknown", report.select("fixture", "1", "性质未知", null, false).rows.single().name)
        assertEquals("elective", report.select("fixture", "1", "选修", null, false).rows.single().name)
    }

    @Test fun emptyCookieNeverStartsRequest() = runTest {
        var calls = 0
        val repo = GradesRepository(GradesHttp(HttpClient(MockEngine {
            calls++
            respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        })), Clock.System)
        val login = repo.beginLogin()
        val empty = listOf(GradesWebCookie("session", "", "app.upc.edu.cn", "/", Long.MAX_VALUE))
        assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(login, landing, empty).error)
        assertEquals(0, calls)
    }

    @Test fun independentRepositoriesShareTransportWithoutSharingAttempts() = runTest {
        var calls = 0
        val sharedHttp = GradesHttp(HttpClient(MockEngine { request ->
            calls++
            val body = if (request.method == HttpMethod.Get) index else """{"e":0,"d":{"list":[]}}"""
            respond(body, headers = headersOf(HttpHeaders.ContentType, "application/json"))
        }))
        val repoA = GradesRepository(sharedHttp, Clock.System)
        val repoB = GradesRepository(sharedHttp, Clock.System)
        val releaseA = CompletableDeferred<Unit>()
        val lateA = async { releaseA.await(); repoA.beginLogin() }
        val loginB = repoB.beginLogin()
        assertNotNull(repoB.completeLogin(loginB, landing, cookie).value)
        releaseA.complete(Unit)
        val loginA = lateA.await()
        repoA.end(loginA)
        val resultB = assertNotNull(repoB.syncTerms(loginB).value)
        assertEquals(3, resultB.terms.size)
        assertTrue(resultB.terms.all { it.state == GradesTermState.LOADED })
        assertEquals(4, calls)
    }

    @Test fun duplicateNameTakesPriorityOverMissingScore() {
        val term = GradesTerm("fixture", "1")
        val rows = listOf(
            GradesCourse(term, 0, "重复课程", null, "1", "必修", null, null, "成绩待核"),
            GradesCourse(term, 1, "重复课程", "90", "1", "必修", "重修", GradesBand.SCORE_90_100, "重修或补考待核"),
            GradesCourse(term, 2, "正常课程", "80", "2", "必修", null, GradesBand.SCORE_80_89, null),
        )
        val report = GradesReport(GradesIndex(listOf(term), term), listOf(
            GradesTermResult(term, GradesTermState.LOADED, rows, null, 1),
        ))
        val selection = report.select(null, null, null, null, false)
        assertEquals(listOf("同名课程待核", "同名课程待核"), selection.rows.take(2).map { it.pendingReason })
        assertEquals(2, selection.summary.pendingCount)
        assertEquals(1, selection.summary.includedCount)
        assertEquals(2.0, selection.summary.attemptedCredits)
        assertEquals(1, report.select(null, null, null, null, true).rows.size)
    }

    @Test fun invalidatedGuardStopsFollowingTerms() = runTest {
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var dataRequests = 0
        val http = GradesHttp(HttpClient(MockEngine { request ->
            if (request.method == HttpMethod.Get) {
                respond(index, headers = headersOf(HttpHeaders.ContentType, "application/json"))
            } else {
                dataRequests++
                started.complete(Unit)
                release.await()
                respond("""{"e":0,"d":{"list":[]}}""", headers = headersOf(HttpHeaders.ContentType, "application/json"))
            }
        }))
        val repo = GradesRepository(http, Clock.System)
        val login = repo.beginLogin()
        assertNotNull(repo.completeLogin(login, landing, cookie).value)
        var current = true
        val result = async { repo.syncTermsWhileCurrent(login) { current } }
        started.await()
        current = false
        release.complete(Unit)
        assertEquals(PocketError.SUPERSEDED, result.await().error)
        assertEquals(1, dataRequests)
    }

}
