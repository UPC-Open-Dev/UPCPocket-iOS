package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.storage.protectLocalStorageDirectory
import com.upcpocket.shared.storage.protectLocalStorageFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.buffered
import kotlinx.io.files.Path
import kotlinx.io.files.SystemFileSystem
import kotlinx.io.readByteArray
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

@Serializable
internal data class TimetableSnapshot(
    val index: TimetableIndex,
    val weeks: List<TimetableWeek> = emptyList(),
    val version: Int = 1,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val ownerKey: String? = null,
)

internal interface TimetableCache {
    suspend fun read(): TimetableSnapshot?
    suspend fun replace(snapshot: TimetableSnapshot, commit: (() -> Unit) -> Unit = { it() })
    suspend fun clear()
}

internal expect fun platformTimetableCache(): TimetableCache

internal class CachingTimetableCache(private val delegate: TimetableCache) : TimetableCache {
    private val lock = Mutex()
    private var loaded = false
    private var cached: TimetableSnapshot? = null

    override suspend fun read(): TimetableSnapshot? = lock.withLock {
        if (loaded) return@withLock cached
        delegate.read().also {
            cached = it
            loaded = true
        }
    }

    override suspend fun replace(snapshot: TimetableSnapshot, commit: (() -> Unit) -> Unit) = lock.withLock {
        loaded = false
        cached = null
        delegate.replace(snapshot, commit)
        cached = snapshot
        loaded = true
    }

    override suspend fun clear() = lock.withLock {
        loaded = false
        cached = null
        delegate.clear()
        cached = null
        loaded = true
    }
}

internal class FileTimetableCache(
    private val directory: Path?,
    private val legacyDirectory: Path? = null,
) : TimetableCache {
    override suspend fun read(): TimetableSnapshot? = onDisk { folder ->
        val file = Path(folder, CACHE_FILE)
        val legacyFolder = legacyDirectory
        val sourceFile = when {
            SystemFileSystem.exists(file) -> file
            legacyFolder != null && legacyFolder != folder -> {
                val legacyFile = Path(legacyFolder, CACHE_FILE)
                if (SystemFileSystem.exists(legacyFile)) legacyFile else return@onDisk null
            }
            else -> return@onDisk null
        }
        val bytes = SystemFileSystem.source(sourceFile).buffered().use { source ->
            if (source.request(MAX_BYTES + 1)) fail(PocketError.STORAGE)
            source.readByteArray()
        }
        val snapshot = json.decodeFromString<TimetableSnapshot>(bytes.decodeToString(throwOnInvalidSequence = true))
        if (snapshot.version != 1) fail(PocketError.STORAGE)
        snapshot
    }

    override suspend fun replace(snapshot: TimetableSnapshot, commit: (() -> Unit) -> Unit) = onDisk { folder ->
        val bytes = json.encodeToString(snapshot).encodeToByteArray()
        if (bytes.size > MAX_BYTES) fail(PocketError.STORAGE)
        SystemFileSystem.createDirectories(folder)
        protectLocalStorageDirectory(folder)
        val pending = Path(folder, PENDING_FILE)
        val target = Path(folder, CACHE_FILE)
        try {
            SystemFileSystem.sink(pending).buffered().use { it.write(bytes) }
            commit { SystemFileSystem.atomicMove(pending, target) }
            protectLocalStorageFile(target)
            val legacyFolder = legacyDirectory
            if (legacyFolder != null && legacyFolder != folder) {
                runCatching { SystemFileSystem.delete(Path(legacyFolder, PENDING_FILE), mustExist = false) }
                runCatching { SystemFileSystem.delete(Path(legacyFolder, CACHE_FILE), mustExist = false) }
            }
        } catch (failure: Exception) {
            runCatching { SystemFileSystem.delete(pending, mustExist = false) }
            throw failure
        }
    }

    override suspend fun clear() = onDisk { folder ->
        SystemFileSystem.delete(Path(folder, PENDING_FILE), mustExist = false)
        SystemFileSystem.delete(Path(folder, CACHE_FILE), mustExist = false)
        val legacyFolder = legacyDirectory
        if (legacyFolder != null && legacyFolder != folder) {
            SystemFileSystem.delete(Path(legacyFolder, PENDING_FILE), mustExist = false)
            SystemFileSystem.delete(Path(legacyFolder, CACHE_FILE), mustExist = false)
        }
    }

    private suspend fun <T> onDisk(operation: (Path) -> T): T = withContext(Dispatchers.IO) {
        try {
            operation(directory ?: fail(PocketError.STORAGE))
        } catch (_: IOException) {
            fail(PocketError.STORAGE)
        } catch (_: SerializationException) {
            fail(PocketError.STORAGE)
        } catch (_: CharacterCodingException) {
            fail(PocketError.STORAGE)
        } catch (_: UnsupportedOperationException) {
            fail(PocketError.STORAGE)
        }
    }

    private companion object {
        const val CACHE_FILE = "timetable.json"
        const val PENDING_FILE = "timetable.pending"
        const val MAX_BYTES = 16L * 1024 * 1024
        val json = Json { encodeDefaults = true; ignoreUnknownKeys = true }
    }
}
