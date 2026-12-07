package com.upcpocket.shared.directory

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class FacultyProfile internal constructor(
    val facultyId: String,
    val name: String,
    val pinyin: String = "",
    val initials: String = "",
    val department: String = "",
    val title: String = "",
    val officialProfileUrl: String? = null,
)

@Serializable
data class FacultyCollege internal constructor(
    val collegeId: String,
    val collegeName: String,
    val shortName: String,
    val officialRosterUrl: String,
    val faculty: List<FacultyProfile>,
)

data class FacultyMatch internal constructor(val college: FacultyCollege, val person: FacultyProfile)

@Serializable
private data class FacultyCatalog(
    val schemaVersion: Int,
    val checkedOn: String,
    val colleges: List<FacultyCollege>,
)

class FacultyDirectory private constructor(
    val checkedOn: String,
    val colleges: List<FacultyCollege>,
) {
    private class IndexedFaculty(val match: FacultyMatch, val collegeId: String, val searchable: String)

    private val entries: List<IndexedFaculty> = colleges.flatMap { college ->
        college.faculty.map { person ->
            val searchable = buildString {
                append(person.name).append(' ')
                append(person.pinyin).append(' ')
                append(person.initials).append(' ')
                append(person.department).append(' ')
                append(person.title).append(' ')
                append(college.collegeName).append(' ')
                append(college.shortName)
            }.lowercase()
            IndexedFaculty(FacultyMatch(college, person), college.collegeId, searchable)
        }
    }

    fun search(collegeId: String?, keyword: String): List<FacultyMatch> {
        val terms = keyword.trim().lowercase().split(whitespace).filter { it.isNotEmpty() }
        return entries.mapNotNull { entry ->
            if ((collegeId == null || entry.collegeId == collegeId) &&
                (terms.isEmpty() || terms.all { it in entry.searchable })
            ) {
                entry.match
            } else {
                null
            }
        }
    }

    companion object {
        private val officialUrl = Regex("https://(?:[a-zA-Z0-9-]+\\.)+upc\\.edu\\.cn(?:/[^\\s]*)?")
        private val date = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")
        private val whitespace = Regex("\\s+")

        fun parse(raw: String): FacultyDirectory? = try {
            val catalog = Json.decodeFromString<FacultyCatalog>(raw)
            val colleges = catalog.colleges
            val people = colleges.flatMap { it.faculty }
            require(catalog.schemaVersion == 1 && catalog.checkedOn.matches(date) && colleges.isNotEmpty())
            require(colleges.map { it.collegeId }.distinct().size == colleges.size)
            require(colleges.all {
                it.collegeId.isNotBlank() && it.collegeName.isNotBlank() && it.shortName.isNotBlank() &&
                    it.officialRosterUrl.matches(officialUrl)
            })
            require(people.isNotEmpty() && people.map { it.facultyId }.distinct().size == people.size)
            require(people.all {
                it.facultyId.isNotBlank() && it.name.isNotBlank() &&
                    (it.officialProfileUrl?.matches(officialUrl) != false)
            })
            FacultyDirectory(catalog.checkedOn, colleges)
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}
