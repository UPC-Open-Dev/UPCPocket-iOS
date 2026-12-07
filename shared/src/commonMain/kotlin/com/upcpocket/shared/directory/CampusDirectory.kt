package com.upcpocket.shared.directory

import com.upcpocket.core.campus.DirectorySearch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class DirectoryPhone(val number: String, val label: String = "")

@Serializable
data class DirectoryMapTarget(val campus: String, val placeId: String, val name: String)

@Serializable
data class DirectoryOffice(
    val id: String, val unit: String, val aliases: List<String> = emptyList(),
    val name: String, val campus: String, val address: String = "",
    val phones: List<DirectoryPhone> = emptyList(), val sources: List<String>, val checkedOn: String = "",
    val duties: String = "", val category: String = "",
    val mapTarget: DirectoryMapTarget? = null,
)

@Serializable
private data class DirectoryCatalog(val offices: List<DirectoryOffice>)

class CampusDirectory private constructor(offices: List<DirectoryOffice>) {
    private class IndexedOffice(val office: DirectoryOffice, val tokens: List<String>)

    private val entries: List<IndexedOffice> = offices.map { office ->
        val tokens = buildList {
            add(office.unit.lowercase())
            add(office.name.lowercase())
            add(office.address.lowercase())
            add(office.duties.lowercase())
            add(office.category.lowercase())
            office.aliases.forEach { add(it.lowercase()) }
            office.phones.forEach {
                add(it.number.lowercase())
                add(it.label.lowercase())
            }
        }
        IndexedOffice(office, tokens)
    }

    fun search(campus: String, keyword: String): List<DirectoryOffice> {
        if (campus != "tdw" && campus != "gzk") return emptyList()
        val terms = keyword.trim().lowercase().split(whitespace).filter { it.isNotEmpty() }
        return entries.mapNotNull { entry ->
            val office = entry.office
            if ((office.campus == campus || office.campus == "all") &&
                (terms.isEmpty() || DirectorySearch.allTermsMatch(terms, entry.tokens))
            ) {
                office
            } else {
                null
            }
        }
    }

    companion object {
        private val whitespace = Regex("\\s+")
        private val phonePattern = Regex("(?:0532[- ]?)?8\\d{7}|400[- ]?\\d{3}[- ]?\\d{4}")
        private val sourceUrlPattern = Regex("https://[a-zA-Z0-9-]+(?:\\.[a-zA-Z0-9-]+)*\\.upc\\.edu\\.cn(?:/[^\\s]*)?")

        fun parse(raw: String): CampusDirectory? = try {
            val offices = Json.decodeFromString<DirectoryCatalog>(raw).offices
            require(offices.isNotEmpty() && offices.map { it.id }.distinct().size == offices.size)
            require(offices.all { office ->
                office.id.isNotBlank() && office.unit.isNotBlank() && office.name.isNotBlank() &&
                    office.campus in listOf("tdw", "gzk", "all") &&
                    (office.phones.isNotEmpty() || office.address.isNotBlank() || office.duties.isNotBlank()) &&
                    (office.mapTarget == null || (
                        office.mapTarget.campus in listOf("tdw", "gzk") &&
                            office.mapTarget.placeId.isNotBlank() &&
                            office.mapTarget.name.isNotBlank()
                        )) &&
                    office.phones.all { it.number.matches(phonePattern) } &&
                    office.sources.isNotEmpty() && office.sources.all { it.matches(sourceUrlPattern) }
            })
            CampusDirectory(offices)
        } catch (_: IllegalArgumentException) { null }
    }
}
