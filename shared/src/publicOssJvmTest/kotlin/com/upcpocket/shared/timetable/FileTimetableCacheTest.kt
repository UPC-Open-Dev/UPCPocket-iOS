package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.timetableCacheFixture
import kotlinx.coroutines.test.runTest
import kotlinx.io.files.Path
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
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
            val fixture = timetableCacheFixture()
            val index = fixture.index
            val week = fixture.weeks.single()
            val original = TimetableSnapshot(index, listOf(week))
            cache.replace(original)
            assertEquals(original, FileTimetableCache(path).read())

            val snapshotFile = folder.resolve("timetable.json")
            val serialized = Files.readString(snapshotFile)
            assertFalse(serialized.contains("\"importedClock\""))
            assertFalse(serialized.contains("\"ownerKey\""))
            assertTrue(serialized.contains("\"examType\":"))
            Files.writeString(snapshotFile, serialized.replace("\"examType\":", "\"importedClock\":null,\"examType\":"))
            assertEquals(original, FileTimetableCache(path).read())

            val owned = original.copy(ownerKey = "owner-digest")
            cache.replace(owned)
            assertTrue(Files.readString(snapshotFile).contains("\"ownerKey\":\"owner-digest\""))
            assertEquals(owned, FileTimetableCache(path).read())

            val replacement = TimetableSnapshot(index)
            cache.replace(replacement)
            assertEquals(replacement, FileTimetableCache(path).read())
            assertFalse(Files.exists(folder.resolve("timetable.pending")))

            val legacyFolder = Files.createTempDirectory("upcpocket-legacy-cache-")
            try {
                val legacyPath = Path(legacyFolder.toString())
                FileTimetableCache(legacyPath).replace(owned)
                val primaryFolder = Files.createTempDirectory("upcpocket-primary-cache-")
                try {
                    val primaryPath = Path(primaryFolder.toString())
                    val migrating = FileTimetableCache(primaryPath, legacyPath)
                    assertEquals(owned, migrating.read())
                    assertFalse(Files.exists(primaryFolder.resolve("timetable.json")))

                    migrating.replace(replacement)
                    assertEquals(replacement, FileTimetableCache(primaryPath).read())
                    assertFalse(Files.exists(legacyFolder.resolve("timetable.json")))

                    FileTimetableCache(legacyPath).replace(owned)
                    migrating.clear()
                    assertNull(migrating.read())
                    assertFalse(Files.exists(primaryFolder.resolve("timetable.json")))
                    assertFalse(Files.exists(legacyFolder.resolve("timetable.json")))
                } finally {
                    Files.deleteIfExists(primaryFolder.resolve("timetable.json"))
                    Files.deleteIfExists(primaryFolder)
                }
            } finally {
                Files.deleteIfExists(legacyFolder.resolve("timetable.json"))
                Files.deleteIfExists(legacyFolder)
            }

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
