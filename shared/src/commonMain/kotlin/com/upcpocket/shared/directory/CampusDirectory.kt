package com.upcpocket.shared.directory

import com.upcpocket.core.campus.DirectorySearch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class DirectoryPhone(val number: String, val label: String = "")

@Serializable
data class DirectoryMapTarget(val campus: String, val placeId: String, val name: String)

@Serializable
data class DirectoryUnit(
    val id: String,
    val name: String,
    val college: Boolean = false,
    val aliases: List<String> = emptyList(),
    val introduction: String = "",
)

@Serializable
data class DirectoryOffice(
    val id: String, val unit: String = "", val aliases: List<String> = emptyList(),
    val name: String, val campus: String = "all", val address: String = "",
    val phones: List<DirectoryPhone> = emptyList(), val sources: List<String>, val checkedOn: String = "",
    val duties: String = "", val category: String = "",
    val mapTarget: DirectoryMapTarget? = null,
    val unitId: String = "",
    val consultations: List<String> = emptyList(),
    val region: String = "",
    val email: String = "",
)

@Serializable
private data class DirectoryCatalog(val offices: List<DirectoryOffice>, val units: List<DirectoryUnit> = emptyList())

class CampusDirectory private constructor(offices: List<DirectoryOffice>, val units: List<DirectoryUnit>) {
    private class IndexedOffice(val office: DirectoryOffice, val tokens: List<String>)

    private val entries: List<IndexedOffice> = offices.map { office ->
        val tokens = buildList {
            add(office.unit.lowercase())
            add(office.name.lowercase())
            add(office.address.lowercase())
            add(office.duties.lowercase())
            add(office.category.lowercase())
            add(office.region.lowercase())
            add(office.email.lowercase())
            office.consultations.forEach { add(it.lowercase()) }
            office.aliases.forEach { add(it.lowercase()) }
            office.phones.forEach {
                add(it.number.lowercase())
                add(it.label.lowercase())
            }
        }
        IndexedOffice(office, tokens)
    }

    fun search(campus: String, keyword: String): List<DirectoryOffice> {
        if (campus !in campusIDs) return emptyList()
        val terms = keyword.trim().lowercase().split(whitespace).filter { it.isNotEmpty() }
        return entries.mapNotNull { entry ->
            val office = entry.office
            if ((campus == "all" || office.campus == campus || (office.campus == "all" && campus in sharedCampusIDs)) &&
                (terms.isEmpty() || DirectorySearch.allTermsMatch(terms, entry.tokens))
            ) {
                office
            } else {
                null
            }
        }
    }

    fun unitsForCampus(campus: String): List<DirectoryUnit> {
        val ids = search(campus, "").map { it.unitId }.toSet()
        return units.filter { it.id in ids }
    }

    fun officesForUnit(unitId: String, campus: String): List<DirectoryOffice> =
        search(campus, "").filter { it.unitId == unitId }

    companion object {
        private val whitespace = Regex("\\s+")
        private val sharedCampusIDs = setOf("tdw", "gzk")
        private val campusIDs = sharedCampusIDs + setOf("dy", "all")
        private val phonePattern = Regex("(?:0532[- ]?)?8\\d{7}|400[- ]?\\d{3}[- ]?\\d{4}|0546[- ]?\\d{7}|1[3-9]\\d{9}")
        private val sourceUrlPattern = Regex("https://[a-zA-Z0-9-]+(?:\\.[a-zA-Z0-9-]+)*\\.upc\\.edu\\.cn(?:/[^\\s]*)?")

        fun parse(raw: String): CampusDirectory? = try {
            val catalog = Json.decodeFromString<DirectoryCatalog>(raw)
            val unitsByID = catalog.units.associateBy { it.id }
            val offices = catalog.offices.map { office ->
                val unit = unitsByID[office.unitId]
                if (unit == null) office else office.copy(
                    unit = office.unit.ifBlank { unit.name },
                    aliases = (office.aliases + unit.aliases).distinct(),
                )
            }
            require(offices.isNotEmpty() && offices.map { it.id }.distinct().size == offices.size)
            require(catalog.units.map { it.id }.distinct().size == catalog.units.size)
            require(catalog.units.all { it.id.isNotBlank() && it.name.isNotBlank() })
            require(catalog.units.isEmpty() || offices.all { office -> office.unitId in unitsByID })
            require(offices.all { office ->
                office.id.isNotBlank() && office.unit.isNotBlank() && office.name.isNotBlank() &&
                    office.campus in campusIDs &&
                    (office.phones.isNotEmpty() || office.address.isNotBlank() || office.duties.isNotBlank()) &&
                    (office.mapTarget == null || (
                        office.mapTarget.campus in sharedCampusIDs &&
                            office.mapTarget.placeId.isNotBlank() &&
                            office.mapTarget.name.isNotBlank()
                        )) &&
                    office.phones.all { it.number.matches(phonePattern) } &&
                    office.sources.isNotEmpty() && office.sources.all { it.matches(sourceUrlPattern) }
            })
            CampusDirectory(offices, catalog.units)
        } catch (_: IllegalArgumentException) { null }
    }
}
