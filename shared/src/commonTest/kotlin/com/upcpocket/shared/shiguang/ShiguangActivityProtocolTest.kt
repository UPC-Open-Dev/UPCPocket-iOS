package com.upcpocket.shared.shiguang

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ShiguangActivityProtocolTest {
    private val path = ShiguangActivityProtocol.ACTIVITY_DETAIL_PATH
    private fun card(href: String = "$path?actvModel.activityId=123") =
        """<div class="li"><a class="ellipsis" href="$href">合成活动</a><div>学时：0</div></div>"""
    private fun list(body: String, extra: String = "") = "<div class='active_2_list'>$body</div>$extra"
    private fun failure(error: PocketError, block: () -> Unit) = assertEquals(error, assertFailsWith<PocketFailure>(block = block).error)

    @Test fun pageAndDetailUseFixedReadTargets() {
        val result = ShiguangActivityProtocol.list(list(card(), "共 3 页"), 1)
        assertEquals(2, result.nextPage)
        val item = result.items.single()
        assertEquals("123", item.id)
        assertEquals("0", item.fields["学时"])
        val request = ShiguangActivityProtocol.detailRequest(item)
        assertEquals(path, request.path)
        assertEquals(mapOf("actvModel.activityId" to "123"), request.parameters)
        assertEquals(mapOf("page" to "2", "oper" to "1", "searchWord" to "合成"), ShiguangActivityProtocol.listParameters(2, "合成"))
        val detail = ShiguangActivityProtocol.detail("""<div class='activeD_l'><h1 class='t2'>活动</h1><div class='li'>活动地点：合成地点</div><div class='djs'>说明<script>secret</script></div></div>""")
        assertEquals("活动", detail.title)
        assertEquals("合成地点", detail.fields["活动地点"])
        assertEquals("说明", detail.description)
    }

    @Test fun emptyExpiredAndMalformedAreDistinct() {
        assertTrue(ShiguangActivityProtocol.list(list("暂无活动"), 1).items.isEmpty())
        assertNull(ShiguangActivityProtocol.list(list(""), 1).nextPage)
        failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.list("<html>unexpected</html>", 1) }
        failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.list(list("<li>unexpected</li>"), 1) }
        failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.list(list("unknown"), 1) }
        failure(PocketError.AUTH_REQUIRED) { ShiguangActivityProtocol.list("""<title>统一身份认证</title><form id='loginForm'></form>""", 1) }
        failure(PocketError.AUTH_REQUIRED) { ShiguangActivityProtocol.list("""{"sessionOutFlag":true}""", 1) }
        failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.detail("<div>not detail</div>") }
    }

    @Test fun fallbackLinkAndSensitiveText() {
        val body = """<div class="li"><a class="ellipsis" href="$path?actvModel.activityId=42">标题</a><a class="more" href="https://evil.example/">更多</a><div>地点：合成地点</div></div>"""
        assertEquals("42", ShiguangActivityProtocol.list(list(body), 1).items.single().id)
        val detail = ShiguangActivityProtocol.detail("""<div class="activeD_l"><div class="t2">标题</div><div class="djs">说明<br>联系人：测试<br>联系电话：13800000000</div></div>""")
        assertEquals("说明", detail.description)
    }

    @Test fun multilineScriptAndDetailFieldsAreHandled() {
        val html = """<script>
<div class="activeD_l">fake</div>
</script>
            <div class="activeD_l"><div class="t2">标题</div><div class="li">活动地点：第一行<br>第二行</div><div class="djs">说明<style>
.hidden { display:none }
</style></div></div>"""
        val detail = ShiguangActivityProtocol.detail(html)
        assertEquals("第一行\n第二行", detail.fields["活动地点"])
        assertEquals("说明", detail.description)
    }

    @Test fun detailTargetsAndParametersAreStrict() {
        val practice = ShiguangActivityProtocol.PRACTICE_DETAIL_PATH
        val item = ShiguangActivityProtocol.list(list(card("$practice?actvModel.activityId=88")), 1).items.single()
        assertEquals(ShiguangActivityKind.SOCIAL_PRACTICE, item.kind)
        assertEquals(practice, ShiguangActivityProtocol.detailRequest(item).path)
        for (href in listOf("https://evil.example$path?actvModel.activityId=1", "$path?actvModel.activityId=1&amp;other=2", "$path?actvModel.activityId=1&amp;actvModel.activityId=2", "$path?actvModel.activityId=x", "$path?actvModel.activityId=1#frag", "/other?actvModel.activityId=1")) {
            failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.list(list(card(href)), 1) }
        }
        failure(PocketError.INVALID_INPUT) { ShiguangActivityProtocol.detailRequest(ShiguangActivity("-1", ShiguangActivityKind.ACTIVITY, "x", emptyMap())) }
        failure(PocketError.INVALID_INPUT) { ShiguangActivityProtocol.listParameters(0, "") }
        failure(PocketError.INVALID_INPUT) { ShiguangActivityProtocol.listParameters(1, " ") }
        failure(PocketError.INVALID_INPUT) { ShiguangActivityProtocol.listParameters(1, "x\n") }
        failure(PocketError.PROTOCOL) { ShiguangActivityProtocol.list(list(card(), "共 0 页"), 1) }
    }
}
