package com.upcpocket.shared

import com.upcpocket.shared.timetable.TimetableCache
import com.upcpocket.shared.timetable.TimetableIndex
import com.upcpocket.shared.timetable.TimetableMeeting
import com.upcpocket.shared.timetable.TimetableTerm
import com.upcpocket.shared.timetable.TimetableWeek
import com.upcpocket.shared.timetable.TimetableSnapshot

internal class TestTimetableCache : TimetableCache {
    private var snapshot: TimetableSnapshot? = null
    var failClear = false
    var failReplace = false
    var beforeCommit: () -> Unit = {}

    override suspend fun read(): TimetableSnapshot? = snapshot

    override suspend fun replace(snapshot: TimetableSnapshot, commit: (() -> Unit) -> Unit) {
        if (failReplace) fail(PocketError.STORAGE)
        beforeCommit()
        commit { this.snapshot = snapshot }
    }

    override suspend fun clear() {
        if (failClear) fail(PocketError.STORAGE)
        snapshot = null
    }
}

internal fun timetableCacheFixture(): TimetableSnapshot {
    val term = TimetableTerm("2026-2027", "1", "第一学期", "2026-09-06", 18)
    val index = TimetableIndex(listOf(term), term, 1, 100)
    val days = (6..12).map { "2026-09-${it.toString().padStart(2, '0')}" }
    val meeting = TimetableMeeting(
        id = "test-meeting", courseId = null, name = "示例课程", date = days.first(), isoWeekday = 7,
        startPeriod = 1, endPeriod = 2, sourcePeriods = listOf(1, 2), teachingWeeks = listOf(1),
        weekLabel = "1", weekType = null, teacher = null, location = null,
        credit = null, courseType = null, examType = null,
    )
    return TimetableSnapshot(index, listOf(TimetableWeek(term, 1, days, listOf(meeting), 200)))
}
