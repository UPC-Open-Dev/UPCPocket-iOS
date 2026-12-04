package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TIMETABLE_WEEK_FIXTURE
import kotlinx.coroutines.test.runTest
import kotlinx.io.files.Path
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FileTimetableCacheTest {
    @Test
    fun snapshotSurvivesReopenAndReplacementAndCanBeCleared() = runTest {
        val folder = Files.createTempDirectory("upcpocket-cache-")
        val path = Path(folder.toString())
        val cache = FileTimetableCache(path)
        try {
            cache.clear()
            assertNull(cache.read())
            val index = TimetableProtocol.index(Json.parseToJsonElement(TIMETABLE_INDEX_FIXTURE).jsonObject, 100)
            val term = assertNotNull(index.currentTerm)
            val week = TimetableProtocol.week(Json.parseToJsonElement(TIMETABLE_WEEK_FIXTURE).jsonObject, term, 1, 200)
            val original = TimetableSnapshot(index, listOf(week))
            cache.replace(original)
            assertEquals(original, FileTimetableCache(path).read())

            val snapshotFile = folder.resolve("timetable.json")
            val serialized = Files.readString(snapshotFile)
            assertFalse(serialized.contains("\"importedClock\""))
            assertTrue(serialized.contains("\"examType\":"))
            Files.writeString(snapshotFile, serialized.replace("\"examType\":", "\"importedClock\":null,\"examType\":"))
            assertEquals(original, FileTimetableCache(path).read())

            val replacement = TimetableSnapshot(index)
            cache.replace(replacement)
            assertEquals(replacement, FileTimetableCache(path).read())
            assertFalse(Files.exists(folder.resolve("timetable.pending")))

            Files.writeString(snapshotFile, Files.readString(snapshotFile).replace("\"version\":1", "\"version\":2"))
            assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { cache.read() }.error)
            cache.clear()
            assertNull(FileTimetableCache(path).read())
        } finally {
            cache.clear()
            Files.deleteIfExists(folder)
        }
    }
}
