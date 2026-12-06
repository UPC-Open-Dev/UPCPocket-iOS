package com.upcpocket.shared.cardbalance

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.StudentIdFormat
import com.upcpocket.shared.storage.protectLocalStorageDirectory
import com.upcpocket.shared.storage.protectLocalStorageFile
import com.upcpocket.shared.storage.sha256Hex
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.buffered
import kotlinx.io.files.Path
import kotlinx.io.files.SystemFileSystem
import kotlinx.io.readByteArray
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

internal interface CardBalanceStore {
    suspend fun read(accountVersion: String, studentId: String): CardBalanceState
    suspend fun save(snapshot: CardBalanceSnapshot, commit: (() -> Unit) -> Unit = { it() }): CardBalanceState
    suspend fun clear()
}

internal expect fun platformCardBalanceRepository(): CardBalanceRepository

@Serializable
internal data class StoredCardBalanceSnapshot(
    val format: String = SNAPSHOT_FORMAT,
    val version: Int = VERSION,
    val accountVersion: String,
    val studentId: String,
    val balanceCents: Long,
    val transitionCents: Long,
    val fetchedAtEpochMillis: Long,
) {
    fun isValid(): Boolean =
        format == SNAPSHOT_FORMAT && version == VERSION &&
            accountVersion.isNotBlank() && StudentIdFormat.isValid(studentId) && fetchedAtEpochMillis > 0L

    fun toPublic(): CardBalanceSnapshot = CardBalanceSnapshot(
        accountVersion = accountVersion,
        studentId = studentId,
        balanceCents = balanceCents,
        transitionCents = transitionCents,
        fetchedAtEpochMillis = fetchedAtEpochMillis,
    )
}

@Serializable
internal data class StoredCardBalanceSample(
    val fetchedAtEpochMillis: Long,
    val balanceCents: Long,
    val transitionCents: Long,
)

@Serializable
internal data class StoredCardBalanceHistory(
    val format: String = HISTORY_FORMAT,
    val version: Int = VERSION,
    val accountVersion: String,
    val studentId: String,
    val samples: List<StoredCardBalanceSample>,
) {
    fun isValid(): Boolean =
        format == HISTORY_FORMAT && version == VERSION &&
            accountVersion.isNotBlank() && StudentIdFormat.isValid(studentId) &&
            samples.size <= MAX_SAMPLES && samples.all { it.fetchedAtEpochMillis > 0L }

    fun toPublic(): List<CardBalanceSample> =
        samples.map { CardBalanceSample(it.fetchedAtEpochMillis, it.balanceCents, it.transitionCents) }
}

@Serializable
internal data class StoredCardBalanceSnapshotPayload(
    val balanceCents: Long,
    val transitionCents: Long,
    val fetchedAtEpochMillis: Long,
) {
    fun toPublic(accountVersion: String, studentId: String): CardBalanceSnapshot = CardBalanceSnapshot(
        accountVersion = accountVersion,
        studentId = studentId,
        balanceCents = balanceCents,
        transitionCents = transitionCents,
        fetchedAtEpochMillis = fetchedAtEpochMillis,
    )
}

@Serializable
internal data class StoredCardBalanceStateV2(
    val format: String = STATE_FORMAT,
    val version: Int = STATE_VERSION,
    val accountVersion: String,
    val ownerDigest: String,
    val snapshot: StoredCardBalanceSnapshotPayload? = null,
    val samples: List<StoredCardBalanceSample> = emptyList(),
) {
    fun isValid(): Boolean =
        format == STATE_FORMAT &&
            version == STATE_VERSION &&
            accountVersion.isNotBlank() &&
            ownerDigest.length == 64 &&
            ownerDigest.all { it in '0'..'9' || it in 'a'..'f' } &&
            (snapshot == null || snapshot.fetchedAtEpochMillis > 0L) &&
            samples.size <= MAX_SAMPLES &&
            samples.all { it.fetchedAtEpochMillis > 0L }
}

@Serializable
private data class StoredCardClearMarker(
    val format: String = CLEAR_MARKER_FORMAT,
    val version: Int = VERSION,
)

internal fun cardBalanceOwnerDigest(accountVersion: String, studentId: String): String =
    sha256Hex("upcpocket.card-balance.v2:$accountVersion:$studentId")

internal fun appendBalanceSamples(
    existingSamples: List<StoredCardBalanceSample>,
    snapshot: CardBalanceSnapshot,
): List<StoredCardBalanceSample> {
    val samples = existingSamples.toMutableList()
    val latest = samples.lastOrNull()
    if (latest != null &&
        latest.balanceCents == snapshot.balanceCents &&
        latest.transitionCents == snapshot.transitionCents &&
        snapshot.fetchedAtEpochMillis >= latest.fetchedAtEpochMillis &&
        snapshot.fetchedAtEpochMillis - latest.fetchedAtEpochMillis < DEDUPE_WINDOW_MS
    ) {
        samples[samples.lastIndex] = latest.copy(fetchedAtEpochMillis = snapshot.fetchedAtEpochMillis)
    } else {
        samples += StoredCardBalanceSample(
            fetchedAtEpochMillis = snapshot.fetchedAtEpochMillis,
            balanceCents = snapshot.balanceCents,
            transitionCents = snapshot.transitionCents,
        )
    }
    while (samples.size > MAX_SAMPLES) samples.removeAt(0)
    return samples.toList()
}

internal fun appendBalanceSample(
    existing: StoredCardBalanceHistory?,
    snapshot: CardBalanceSnapshot,
): StoredCardBalanceHistory {
    val sameOwner = existing != null &&
        existing.accountVersion == snapshot.accountVersion &&
        existing.studentId == snapshot.studentId
    val samples = appendBalanceSamples(if (sameOwner) existing.samples else emptyList(), snapshot)
    return StoredCardBalanceHistory(
        accountVersion = snapshot.accountVersion,
        studentId = snapshot.studentId,
        samples = samples,
    )
}

internal class FileCardBalanceStore(private val directory: Path?) : CardBalanceStore {
    override suspend fun read(accountVersion: String, studentId: String): CardBalanceState = onDisk { dir ->
        if (isClearPending(dir)) fail(PocketError.STORAGE)
        val expectedDigest = cardBalanceOwnerDigest(accountVersion, studentId)
        val stateV2 = readStateV2(dir)
        if (stateV2 != null) {
            if (stateV2.accountVersion != accountVersion || stateV2.ownerDigest != expectedDigest) {
                return@onDisk CardBalanceState(null, emptyList())
            }
            val publicSnapshot = stateV2.snapshot?.toPublic(accountVersion, studentId)
            val publicHistory = stateV2.samples.map {
                CardBalanceSample(it.fetchedAtEpochMillis, it.balanceCents, it.transitionCents)
            }
            return@onDisk CardBalanceState(publicSnapshot, publicHistory)
        }
        val legacySnapshot = readLegacySnapshot(dir)?.takeIf {
            it.accountVersion == accountVersion && it.studentId == studentId
        }?.toPublic()
        val legacyHistory = readLegacyHistory(dir)?.takeIf {
            it.accountVersion == accountVersion && it.studentId == studentId
        }?.toPublic().orEmpty()
        CardBalanceState(legacySnapshot, legacyHistory)
    }

    override suspend fun save(snapshot: CardBalanceSnapshot, commit: (() -> Unit) -> Unit): CardBalanceState = onDisk { dir ->
        if (isClearPending(dir)) fail(PocketError.STORAGE)
        SystemFileSystem.createDirectories(dir)
        protectLocalStorageDirectory(dir)

        val ownerDigest = cardBalanceOwnerDigest(snapshot.accountVersion, snapshot.studentId)
        val existingSamples = loadExistingSamples(dir, snapshot, ownerDigest)
        var nextSamples = appendBalanceSamples(existingSamples, snapshot)
        val storedSnapshot = StoredCardBalanceSnapshotPayload(
            balanceCents = snapshot.balanceCents,
            transitionCents = snapshot.transitionCents,
            fetchedAtEpochMillis = snapshot.fetchedAtEpochMillis,
        )
        var nextState = StoredCardBalanceStateV2(
            accountVersion = snapshot.accountVersion,
            ownerDigest = ownerDigest,
            snapshot = storedSnapshot,
            samples = nextSamples,
        )
        var encodedBytes = json.encodeToString(nextState).encodeToByteArray()
        val trimmed = nextSamples.toMutableList()
        while (encodedBytes.size > MAX_STATE_BYTES && trimmed.isNotEmpty()) {
            trimmed.removeAt(0)
            nextSamples = trimmed.toList()
            nextState = nextState.copy(samples = nextSamples)
            encodedBytes = json.encodeToString(nextState).encodeToByteArray()
        }
        if (encodedBytes.size > MAX_STATE_BYTES) fail(PocketError.STORAGE)

        val stateFile = Path(dir, STATE_FILE)
        val statePending = Path(dir, STATE_PENDING_FILE)
        try {
            SystemFileSystem.sink(statePending).buffered().use { it.write(encodedBytes) }
            commit {
                if (isClearPending(dir)) fail(PocketError.STORAGE)
                SystemFileSystem.atomicMove(statePending, stateFile)
            }
            protectLocalStorageFile(stateFile)
            // Best-effort removal of legacy plaintext v1 files after atomic v2 commit.
            for (legacy in LEGACY_FILES) {
                runCatching { SystemFileSystem.delete(Path(dir, legacy), mustExist = false) }
            }
        } catch (failure: Exception) {
            runCatching { SystemFileSystem.delete(statePending, mustExist = false) }
            throw failure
        }
        val publicHistory = nextSamples.map {
            CardBalanceSample(it.fetchedAtEpochMillis, it.balanceCents, it.transitionCents)
        }
        CardBalanceState(snapshot, publicHistory)
    }

    override suspend fun clear() = onDisk { dir ->
        SystemFileSystem.createDirectories(dir)
        protectLocalStorageDirectory(dir)
        val marker = Path(dir, CLEAR_MARKER_FILE)
        val markerPending = Path(dir, CLEAR_MARKER_PENDING_FILE)
        val markerBytes = json.encodeToString(StoredCardClearMarker()).encodeToByteArray()
        try {
            SystemFileSystem.sink(markerPending).buffered().use { it.write(markerBytes) }
            SystemFileSystem.atomicMove(markerPending, marker)
        } catch (failure: Exception) {
            runCatching { SystemFileSystem.delete(markerPending, mustExist = false) }
            throw failure
        }
        for (name in listOf(STATE_PENDING_FILE, STATE_FILE) + LEGACY_FILES) {
            val target = Path(dir, name)
            SystemFileSystem.delete(target, mustExist = false)
            if (SystemFileSystem.exists(target)) fail(PocketError.STORAGE)
        }
        SystemFileSystem.delete(marker, mustExist = false)
        if (SystemFileSystem.exists(marker)) fail(PocketError.STORAGE)
    }

    private fun isClearPending(dir: Path): Boolean =
        SystemFileSystem.exists(Path(dir, CLEAR_MARKER_FILE)) ||
            SystemFileSystem.exists(Path(dir, CLEAR_MARKER_PENDING_FILE))

    private fun loadExistingSamples(
        dir: Path,
        snapshot: CardBalanceSnapshot,
        ownerDigest: String,
    ): List<StoredCardBalanceSample> {
        val stateV2 = readStateV2(dir)
        if (stateV2 != null) {
            return if (stateV2.accountVersion == snapshot.accountVersion && stateV2.ownerDigest == ownerDigest) {
                stateV2.samples
            } else {
                emptyList()
            }
        }
        val legacyHistory = readLegacyHistory(dir) ?: return emptyList()
        return if (legacyHistory.accountVersion == snapshot.accountVersion &&
            legacyHistory.studentId == snapshot.studentId
        ) {
            legacyHistory.samples
        } else {
            emptyList()
        }
    }

    private fun readStateV2(dir: Path): StoredCardBalanceStateV2? {
        val file = Path(dir, STATE_FILE)
        if (!SystemFileSystem.exists(file)) return null
        val bytes = SystemFileSystem.source(file).buffered().use { source ->
            if (source.request(MAX_STATE_BYTES + 1L)) fail(PocketError.STORAGE)
            source.readByteArray()
        }
        val parsed = json.decodeFromString<StoredCardBalanceStateV2>(bytes.decodeToString(throwOnInvalidSequence = true))
        if (!parsed.isValid()) fail(PocketError.STORAGE)
        return parsed
    }

    private fun readLegacySnapshot(dir: Path): StoredCardBalanceSnapshot? {
        val file = Path(dir, SNAPSHOT_FILE)
        if (!SystemFileSystem.exists(file)) return null
        val bytes = SystemFileSystem.source(file).buffered().use { source ->
            if (source.request(MAX_SNAPSHOT_BYTES + 1L)) fail(PocketError.STORAGE)
            source.readByteArray()
        }
        val parsed = json.decodeFromString<StoredCardBalanceSnapshot>(bytes.decodeToString(throwOnInvalidSequence = true))
        if (!parsed.isValid()) fail(PocketError.STORAGE)
        return parsed
    }

    private fun readLegacyHistory(dir: Path): StoredCardBalanceHistory? {
        val file = Path(dir, HISTORY_FILE)
        if (!SystemFileSystem.exists(file)) return null
        val bytes = SystemFileSystem.source(file).buffered().use { source ->
            if (source.request(MAX_HISTORY_BYTES + 1L)) fail(PocketError.STORAGE)
            source.readByteArray()
        }
        val parsed = json.decodeFromString<StoredCardBalanceHistory>(bytes.decodeToString(throwOnInvalidSequence = true))
        if (!parsed.isValid()) fail(PocketError.STORAGE)
        return parsed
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
        const val STATE_FILE = "card-balance-state-v2.json"
        const val STATE_PENDING_FILE = "card-balance-state-v2.pending"
        const val SNAPSHOT_FILE = "card-balance-v1.json"
        const val SNAPSHOT_PENDING_FILE = "card-balance-v1.pending"
        const val HISTORY_FILE = "card-balance-history-v1.json"
        const val HISTORY_PENDING_FILE = "card-balance-history-v1.pending"
        val LEGACY_FILES = listOf(SNAPSHOT_PENDING_FILE, SNAPSHOT_FILE, HISTORY_PENDING_FILE, HISTORY_FILE)
        const val CLEAR_MARKER_FILE = "card-balance-clear.marker"
        const val CLEAR_MARKER_PENDING_FILE = "card-balance-clear.pending"
        const val MAX_SNAPSHOT_BYTES = 8 * 1024
        const val MAX_HISTORY_BYTES = 64 * 1024
        const val MAX_STATE_BYTES = 72 * 1024
        val json = Json { encodeDefaults = true; ignoreUnknownKeys = false }
    }
}

internal class InMemoryCardBalanceStore : CardBalanceStore {
    private var snapshot: StoredCardBalanceSnapshot? = null
    private var history: StoredCardBalanceHistory? = null
    var clearPending: Boolean = false

    override suspend fun read(accountVersion: String, studentId: String): CardBalanceState {
        if (clearPending) fail(PocketError.STORAGE)
        val currentSnapshot = snapshot?.takeIf {
            it.isValid() && it.accountVersion == accountVersion && it.studentId == studentId
        }?.toPublic()
        val currentHistory = history?.takeIf {
            it.isValid() && it.accountVersion == accountVersion && it.studentId == studentId
        }?.toPublic().orEmpty()
        return CardBalanceState(currentSnapshot, currentHistory)
    }

    override suspend fun save(snapshot: CardBalanceSnapshot, commit: (() -> Unit) -> Unit): CardBalanceState {
        if (clearPending) fail(PocketError.STORAGE)
        val updatedHistory = appendBalanceSample(history, snapshot)
        val nextSnapshot = StoredCardBalanceSnapshot(
            accountVersion = snapshot.accountVersion,
            studentId = snapshot.studentId,
            balanceCents = snapshot.balanceCents,
            transitionCents = snapshot.transitionCents,
            fetchedAtEpochMillis = snapshot.fetchedAtEpochMillis,
        )
        commit {
            if (clearPending) fail(PocketError.STORAGE)
            this.snapshot = nextSnapshot
            this.history = updatedHistory
        }
        return CardBalanceState(snapshot, updatedHistory.toPublic())
    }

    override suspend fun clear() {
        clearPending = true
        snapshot = null
        history = null
        clearPending = false
    }
}

private const val STATE_FORMAT = "upcpocket.card-balance.state"
private const val SNAPSHOT_FORMAT = "upcpocket.card-balance"
private const val HISTORY_FORMAT = "upcpocket.card-balance.history"
private const val CLEAR_MARKER_FORMAT = "upcpocket.card-balance.clear"
private const val STATE_VERSION = 2
private const val VERSION = 1
internal const val MAX_SAMPLES = 500
internal const val DEDUPE_WINDOW_MS = 30 * 60 * 1000L
