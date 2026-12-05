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
