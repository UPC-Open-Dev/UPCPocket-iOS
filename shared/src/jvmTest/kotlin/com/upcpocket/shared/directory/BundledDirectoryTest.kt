package com.upcpocket.shared.directory

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class BundledDirectoryTest {
    @Test fun bundledDirectoryIsValidAndContainsThreeCampuses() {
        val file = sequenceOf(File("../iosApp/Sources/DirectoryData.json"), File("iosApp/Sources/DirectoryData.json"))
            .first { it.isFile }
        val directory = assertNotNull(CampusDirectory.parse(file.readText(Charsets.UTF_8)))
        assertEquals(124, directory.search("all", "").size)
        assertEquals(39, directory.units.size)
        assertEquals(202, directory.search("all", "").sumOf { it.phones.size })
        assertEquals(93, directory.search("tdw", "").size)
        assertEquals(33, directory.search("gzk", "").size)
        assertEquals("东营科教园区后勤与供暖", directory.search("dy", "0546").single().name)
        assertTrue(directory.unitsForCampus("dy").none { it.college })
    }
}
