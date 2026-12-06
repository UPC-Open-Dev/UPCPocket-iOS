// Adapted from UPCPocket Android cbb8216271f7259c7f239e6f4b9839acb6cb9107.
// Copyright (c) 2026 3beuml. MIT License; preserve the upstream license when distributing.
package com.upcpocket.shared.jwxt

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class JwxtExamProtocolTest {
    private val header = "<tr><th>序号</th><th>校区</th><th>考试校区</th><th>场次</th><th>课程编号</th><th>课程名称</th><th>授课教师</th><th>考试时间</th><th>考场</th><th>座位号</th><th>准考证号</th><th>备注</th></tr>"

    @Test fun profileRequiresUnambiguousFullStudentId() {
        val parsed = JwxtExamProtocol.parseIdentity("<table id='xjkpTable'><tr><td>学号</td><td>2026000001</td></tr></table>")
        assertEquals(JwxtExamStatus.SUCCESS, parsed.status)
        assertEquals("2026000001", parsed.studentId)
        assertEquals(JwxtExamStatus.IDENTITY_MISSING, JwxtExamProtocol.parseIdentity("<table id='xjkpTable'><tr><td>姓名</td><td>合成</td></tr></table>").status)
        assertEquals(JwxtExamStatus.IDENTITY_MISSING, JwxtExamProtocol.parseIdentity("<table id='xjkpTable'><tr><td>学号: 111</td><td>学号: 222</td></tr></table>").status)
        assertNull(JwxtExamProtocol.parseIdentity("<table id='xjkpTable'></table>").studentId)
    }

    @Test fun optionsAndOneKindOfExams() {
        val options = JwxtExamProtocol.parseOptions("<select id='xnxqid'><option value='2026' selected>合成学期</option></select><select name='xqlb'><option value='1'>普通</option></select>")
        assertEquals(JwxtExamStatus.SUCCESS, options.status)
        assertEquals(true, options.terms.single().selected)
        assertEquals("1", options.categories.single().value)
        val html = "<table id='dataList'>$header<tr><td>1</td><td>甲</td><td>乙</td><td>一</td><td>C1</td><td>合成课程</td><td>教师</td><td>12月</td><td>教室</td><td>1</td><td>合成</td><td></td></tr></table>"
        val result = JwxtExamProtocol.parseArrangements(html)
        assertEquals(JwxtExamStatus.SUCCESS, result.status)
        assertEquals("合成课程", result.items.single().courseName)
        assertEquals("教室", result.items.single().room)
    }

    @Test fun androidExamFixturesPreserveCourseFieldsAndExplicitEmpty() {
        val inClassHtml = """
            <table id="dataList">
              <tr><th>学年学期</th><th>课程编号</th><th>课程名称</th><th>考试周次</th><th>星期</th><th>节次</th><th>监考/主考</th><th>教室</th><th>考试时间</th><th>类型</th><th>备注</th></tr>
              <tr><td>2025-2026-1</td><td>CS202</td><td>合成数据结构</td><td>16</td><td>三</td><td>1-2</td><td>张老师</td><td>讲堂群101</td><td>2025-12-20 08:30</td><td>提前期末考试</td><td></td></tr>
            </table>
        """.trimIndent()
        val inClass = JwxtExamProtocol.parseInClassExams(inClassHtml)
        assertEquals(JwxtExamStatus.SUCCESS, inClass.status)
        assertEquals("合成数据结构", inClass.items.single().courseName)
        assertEquals("1-2", inClass.items.single().section)

        val levelHtml = """
            <table id="dataList">
              <tr><th>序号</th><th>考级课程（等级）</th><th>分数类成绩</th><th>等级类成绩</th><th>开始时间</th><th>结束时间</th><th>审核状态</th><th>笔试</th><th>机试</th><th>总成绩</th><th>非百分制成绩</th></tr>
              <tr><td>1</td><td>大学英语四级</td><td>560</td><td></td><td>2025-06-14</td><td>2025-06-14</td><td>通过</td><td>560</td><td></td><td>560</td><td></td></tr>
            </table>
        """.trimIndent()
        val levels = JwxtExamProtocol.parseLevelExams(levelHtml)
        assertEquals(JwxtExamStatus.SUCCESS, levels.status)
        assertEquals("大学英语四级", levels.items.single().examCourse)
        assertEquals("560", levels.items.single().totalScore)
        assertEquals(JwxtExamStatus.PROTOCOL_ERROR, JwxtExamProtocol.parseLevelExams(inClassHtml).status)

        val scriptNoise = """<script>var tpl = "<table class='tmp'><tr><td>";</script>"""
        val deferredHtml = """
            <html><head>$scriptNoise</head><body>
            <table class="layui-table">
              <tr><th>序号</th><th>学年学期</th><th>课程编号</th><th>课程名称</th><th>学时</th><th>学分</th><th>考试方式</th><th>成绩标识</th><th>缓考原因</th><th>审核状态</th><th>申请时间</th><th>操作</th></tr>
              <tr><td colspan="12">未查询到数据</td></tr>
            </table>
            </body></html>
        """.trimIndent()
        assertEquals(JwxtExamStatus.EMPTY, JwxtExamProtocol.parseDeferredExams(deferredHtml).status)
        val deferredWithRecord = deferredHtml.replace(
            "<td colspan=\"12\">未查询到数据</td>",
            "<td>1</td><td>2026-1</td><td>C1</td><td>合成课程</td><td>32</td><td>2</td><td>考试</td>" +
                "<td></td><td>合成原因</td><td>通过</td><td>2026-01-01</td><td></td>",
        )
        assertEquals("合成原因", JwxtExamProtocol.parseDeferredExams(deferredWithRecord).items.single().reason)
        assertEquals(
            JwxtMakeupStatus.OUTSIDE_REGISTRATION_PERIOD,
            JwxtExamProtocol.parseMakeupStatus("<html><body>提示：当前不在报名时间</body></html>"),
        )
    }

    @Test fun emptyExpiredAndMalformedAreDistinct() {
        assertEquals(JwxtExamStatus.EMPTY, JwxtExamProtocol.parseArrangements("<table id='dataList'>$header<tr><td colspan='12'>暂无数据</td></tr></table>").status)
        assertEquals(JwxtExamStatus.PROTOCOL_ERROR, JwxtExamProtocol.parseArrangements("<table id='dataList'><tr><th>未知</th></tr></table>").status)
        assertEquals(JwxtExamStatus.PROTOCOL_ERROR, JwxtExamProtocol.parseArrangements("<table id='dataList'>$header<tr><td>短行</td></tr></table>").status)
        val expired = "<a href='https://cas.upc.edu.cn/cas/login'>登录</a>"
        assertEquals(JwxtExamStatus.AUTH_REQUIRED, JwxtExamProtocol.parseIdentity(expired).status)
        assertEquals(JwxtExamStatus.AUTH_REQUIRED, JwxtExamProtocol.parseOptions(expired).status)
        assertEquals(JwxtExamStatus.AUTH_REQUIRED, JwxtExamProtocol.parseArrangements(expired).status)
    }
}
