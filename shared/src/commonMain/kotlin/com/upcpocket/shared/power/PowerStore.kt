package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.storage.protectLocalStorageDirectory
import com.upcpocket.shared.storage.protectLocalStorageFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.buffered
import kotlinx.io.files.Path
import kotlinx.io.files.SystemFileSystem
import kotlinx.io.readByteArray
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

internal class FilePowerStore(private val directory: Path?) : PowerStore {
    override suspend fun read(): PowerRecord? = disk { dir ->
        val file = Path(dir, "power.json")
        if (!SystemFileSystem.exists(file)) return@disk null
        val bytes = SystemFileSystem.source(file).buffered().use {
            if (it.request(16385)) fail(PocketError.STORAGE)
            it.readByteArray()
        }
        json.decodeFromString<PowerRecord>(bytes.decodeToString(throwOnInvalidSequence = true))
    }

    override suspend fun write(record: PowerRecord) = disk { dir ->
        SystemFileSystem.createDirectories(dir)
        protectLocalStorageDirectory(dir)
        val pending = Path(dir, "power.pending")
        val target = Path(dir, "power.json")
        try {
            SystemFileSystem.sink(pending).buffered().use { it.write(json.encodeToString(record).encodeToByteArray()) }
            SystemFileSystem.atomicMove(pending, target)
            protectLocalStorageFile(target)
        } catch (e: Exception) {
            runCatching { SystemFileSystem.delete(pending, mustExist = false) }; throw e
        }
    }

    override suspend fun clear() = disk { dir ->
        SystemFileSystem.delete(Path(dir, "power.pending"), mustExist = false)
        SystemFileSystem.delete(Path(dir, "power.json"), mustExist = false)
    }

    private suspend fun <T> disk(block: (Path) -> T): T = withContext(Dispatchers.IO) {
        try { block(directory ?: fail(PocketError.STORAGE)) }
        catch (_: IOException) { fail(PocketError.STORAGE) }
        catch (_: SerializationException) { fail(PocketError.STORAGE) }
        catch (_: CharacterCodingException) { fail(PocketError.STORAGE) }
        catch (_: UnsupportedOperationException) { fail(PocketError.STORAGE) }
    }

    private companion object {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    }
}
