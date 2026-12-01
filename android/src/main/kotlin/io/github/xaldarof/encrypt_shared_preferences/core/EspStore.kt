package io.github.xaldarof.encrypt_shared_preferences.core

import android.content.Context
import android.os.Build
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet

/** A committed change. Never carries values. */
data class EspEvent(
    val storeName: String,
    val key: String?,
    val type: Type,
    val revision: Long,
    val origin: String?,
) {
    enum class Type { CREATED, UPDATED, REMOVED, CLEARED, RESET, KEY_ROTATED, MIGRATION_COMPLETED }
}

/** One change reported by [EspStore.changesSince]. */
data class Change(val key: String, val type: EspEvent.Type, val revision: Long)

/**
 * What changed after a revision. When [complete] is false, history was
 * trimmed and the caller must reload everything.
 */
data class Changes(val revision: Long, val complete: Boolean, val changes: List<Change>)

/** The outcome of [EspStore.rotateKey]. */
data class RotationResult(val revision: Long, val keyVersion: Int)

/** How a migration treats keys that already exist in the target store. */
enum class ConflictPolicy { FAIL, KEEP_TARGET, OVERWRITE }

/**
 * A migration into this store. [digests] hold [ValueDigest] of every entry as
 * the source read it; the staged result must match them before it commits.
 */
data class MigrationRequest(
    val id: String,
    val source: String,
    val entries: Map<String, StoredValue>,
    val digests: Map<String, String>,
    val policy: ConflictPolicy,
    val force: Boolean,
)

data class MigrationOutcome(
    val revision: Long,
    val migratedKeys: List<String>,
    val skippedKeys: List<String>,
    val alreadyMigrated: Boolean,
)

/** Thrown by the crash-injection hook in tests. */
internal class SimulatedCrash(val step: String) : RuntimeException("simulated crash after $step")

/** The outcome of a write; unchanged keys are in neither list. */
data class WriteResult(
    val revision: Long,
    val changedKeys: List<String>,
    val createdKeys: List<String>,
)

/**
 * The native encrypted store: the single source of truth that both the
 * Flutter plugin (any number of engines) and native app code read and write.
 *
 * All entries are held decrypted in memory and persisted as one ciphertext
 * format v2 envelope in `<store>.esp2`, written atomically on every commit.
 * Commits are serialised by a per-store lock and each increases the revision
 * by exactly one. Listeners run while the lock is held, in revision order, and
 * must only hand events off (the plugin posts them to the main thread).
 *
 * Files live in [Context.getNoBackupFilesDir], which Auto Backup never copies:
 * a restored device would not have the Keystore key needed to read them.
 */
class EspStore internal constructor(
    val name: String,
    directory: File,
    wrapper: KeyWrapper,
) {
    private val lock = Any()
    private val dataFile = File(directory, "$name.esp2")
    private val keyRing = KeyRing(File(directory, "$name.keys"), wrapper)
    private val keyWrapper = wrapper

    private var opened = false
    private var startRevision = 0L
    private var dataKey: ByteArray = ByteArray(0)
    private var keyVersion = 1
    private var revision = 0L
    private var entries: Map<String, StoredValue> = emptyMap()
    private var tombstones: Map<String, Long> = emptyMap()
    private var horizon = 0L
    private var migrations: Map<String, String> = emptyMap()

    /** Test hook: throws [SimulatedCrash] after the named step ("rotate:2", "migrate:1"). */
    internal var crashAfter: String? = null

    private fun step(name: String) {
        if (crashAfter == name) throw SimulatedCrash(name)
    }

    /**
     * Opens the store if needed, applying the key-state rules:
     *
     * - no data file: any stale key (an iOS-style leftover, or an interrupted
     *   first start) is discarded and a new key and empty store are created;
     * - data file with a missing or invalidated key: [EspException.KeyUnavailable],
     *   the file is kept, and only [reset] leaves this state;
     * - data that fails authentication: [EspException.Corrupted], file kept.
     */
    fun open() {
        synchronized(lock) { ensureOpen() }
    }

    private fun ensureOpen() {
        if (opened) return
        AtomicFiles.discardPartialWrite(dataFile)
        val bytes = AtomicFiles.read(dataFile)
        if (bytes == null) {
            if (keyRing.exists() || keyWrapper.exists()) keyRing.delete()
            dataKey = keyRing.create()
            keyVersion = 1
            // Continue after a reset's last revision so observers never see
            // the revision go backwards.
            revision = startRevision
            horizon = startRevision
            entries = emptyMap()
            tombstones = emptyMap()
            migrations = emptyMap()
            persist(entries, tombstones, revision)
        } else {
            val header = Envelope.readHeader(bytes)
            if (!keyRing.exists()) throw EspException.KeyUnavailable("keyring is missing")
            val key = keyRing.unwrap(header.keyVersion)
            val decoded = Envelope.open(bytes, name) { key }
            dataKey = key
            keyVersion = header.keyVersion
            revision = decoded.header.revision
            val contents = Payload.decodeContents(decoded.plaintext)
            entries = contents.entries
            tombstones = contents.tombstones
            horizon = contents.horizon
            migrations = contents.migrations
            recoverKeyRing(header.keyVersion)
        }
        opened = true
    }

    fun revision(): Long = synchronized(lock) { ensureOpen(); revision }

    fun snapshot(): Pair<Long, Map<String, StoredValue>> =
        synchronized(lock) { ensureOpen(); revision to entries }

    operator fun get(key: String): StoredValue? = synchronized(lock) { ensureOpen(); entries[key] }

    fun keys(): Set<String> = synchronized(lock) { ensureOpen(); entries.keys.toSet() }

    /** True when the store's KEK lives in secure hardware; null when unknown. */
    fun isHardwareBacked(): Boolean? = keyWrapper.isHardwareBacked()

    /**
     * Writes [values] in one commit. Values equal to the stored ones are
     * skipped; if nothing changes, nothing is written and no event is sent.
     */
    fun putAll(values: Map<String, StoredValue>, origin: String?): WriteResult = synchronized(lock) {
        ensureOpen()
        val changed = values.filter { (key, value) -> !value.sameContent(entries[key]) }
        if (changed.isEmpty()) return WriteResult(revision, emptyList(), emptyList())
        val next = revision + 1
        val created = changed.keys.filter { it !in entries }
        val updated = LinkedHashMap(entries)
        for ((key, value) in changed) updated[key] = value.copy(revision = next)
        commit(updated, tombstones - changed.keys, next)
        for (key in changed.keys) {
            val type = if (key in created) EspEvent.Type.CREATED else EspEvent.Type.UPDATED
            dispatch(EspEvent(name, key, type, next, origin))
        }
        WriteResult(next, changed.keys.toList(), created)
    }

    /**
     * Removes [keys] in one commit, skipping keys that do not exist. With
     * [clear], removes every key and also sends a store-wide cleared event.
     */
    fun removeAll(keys: Collection<String>, clear: Boolean, origin: String?): WriteResult =
        synchronized(lock) {
            ensureOpen()
            val removed = (if (clear) entries.keys else keys.filter { it in entries }).toList()
            if (removed.isEmpty() && !clear) return WriteResult(revision, emptyList(), emptyList())
            val next = revision + 1
            commit(entries - removed.toSet(), tombstones + removed.associateWith { next }, next)
            for (key in removed) dispatch(EspEvent(name, key, EspEvent.Type.REMOVED, next, origin))
            if (clear) dispatch(EspEvent(name, null, EspEvent.Type.CLEARED, next, origin))
            WriteResult(next, removed, emptyList())
        }

    /**
     * Deletes the data file and the key, then starts an empty store with a
     * new key. This is the only way out of [EspException.KeyUnavailable].
     */
    fun reset(origin: String?) = synchronized(lock) {
        // The header is not encrypted, so the last revision is readable even
        // when the key is lost.
        val last = AtomicFiles.read(dataFile)?.let {
            try {
                Envelope.readHeader(it).revision
            } catch (e: EspException) {
                null
            }
        } ?: revision
        AtomicFiles.delete(dataFile)
        keyRing.delete()
        opened = false
        startRevision = last + 1
        ensureOpen()
        startRevision = 0
        dispatch(EspEvent(name, null, EspEvent.Type.RESET, revision, origin))
    }

    /**
     * Changes committed after [sinceRevision], oldest first. Keys that exist
     * are reported as updated (whether they were created or updated is not
     * kept); removed keys come from tombstones. Incomplete when
     * [sinceRevision] is older than the trimmed history, or newer than the
     * store (it was reset or replaced).
     */
    fun changesSince(sinceRevision: Long): Changes = synchronized(lock) {
        ensureOpen()
        if (sinceRevision < horizon || sinceRevision > revision) {
            return Changes(revision, complete = false, changes = emptyList())
        }
        val changes = ArrayList<Change>()
        for ((key, value) in entries) {
            if (value.revision > sinceRevision) changes.add(Change(key, EspEvent.Type.UPDATED, value.revision))
        }
        for ((key, removedAt) in tombstones) {
            if (removedAt > sinceRevision) changes.add(Change(key, EspEvent.Type.REMOVED, removedAt))
        }
        changes.sortWith(compareBy<Change> { it.revision }.thenBy { it.key })
        Changes(revision, complete = true, changes = changes)
    }

    private fun commit(next: Map<String, StoredValue>, nextTombstones: Map<String, Long>, nextRevision: Long) {
        var kept = nextTombstones
        var nextHorizon = horizon
        if (kept.size > MAX_TOMBSTONES) {
            val sorted = kept.entries.sortedBy { it.value }
            val dropped = sorted.take(kept.size - MAX_TOMBSTONES)
            nextHorizon = maxOf(nextHorizon, dropped.last().value)
            kept = sorted.drop(dropped.size).associate { it.key to it.value }
        }
        persist(next, kept, nextRevision, nextHorizon)
        entries = next
        tombstones = kept
        horizon = nextHorizon
        revision = nextRevision
    }

    private fun persist(
        values: Map<String, StoredValue>,
        removed: Map<String, Long>,
        atRevision: Long,
        atHorizon: Long = horizon,
    ) {
        val plaintext = Payload.encode(PayloadContents(values, removed, atHorizon, migrations))
        AtomicFiles.write(dataFile, Envelope.seal(dataKey, keyVersion, atRevision, name, plaintext))
    }

    /**
     * Finishes or undoes an interrupted rotation, now that the data file has
     * been read with key [inUse]:
     *
     * | interrupted after | state found                    | repair               |
     * |-------------------|--------------------------------|----------------------|
     * | 1 (key added)     | data under N; N+1 pending      | drop N+1             |
     * | 2 (file staged)   | as 1, plus a .tmp (discarded)  | drop N+1             |
     * | 3 (file replaced) | data under N+1; N+1 pending    | promote N+1, drop N  |
     * | 4 (states saved)  | data under N+1; N retired      | drop N               |
     *
     * A key is deleted only after data encrypted with its successor has been
     * read back successfully, which is what reaching this point means.
     */
    private fun recoverKeyRing(inUse: Int) {
        val items = keyRing.items()
        val stale = items.filter { it.version != inUse }.map { it.version }.toSet()
        val inUseState = items.first { it.version == inUse }.state
        if (stale.isNotEmpty() || inUseState != KeyRing.State.ACTIVE) {
            keyRing.update(mapOf(inUse to KeyRing.State.ACTIVE), remove = stale)
        }
    }

    /**
     * Re-encrypts the store under a new data key, then retires the old one.
     * Readable at every point of failure: see [recoverKeyRing]. Concurrent
     * reads and writes wait for the lock; observers receive a key-rotated
     * event.
     */
    fun rotateKey(origin: String?): RotationResult = synchronized(lock) {
        ensureOpen()
        val oldVersion = keyVersion
        val newVersion = keyRing.items().maxOf { it.version } + 1
        val newKey = keyRing.addPending(newVersion)
        step("rotate:1")
        val next = revision + 1
        val plaintext = Payload.encode(PayloadContents(entries, tombstones, horizon, migrations))
        val staged = AtomicFiles.writeStaged(dataFile, Envelope.seal(newKey, newVersion, next, name, plaintext))
        val check = Envelope.open(staged.readBytes(), name) { newKey }
        if (!check.plaintext.contentEquals(plaintext)) {
            staged.delete()
            keyRing.update(remove = setOf(newVersion))
            throw EspException.VerificationFailed("re-encrypted store did not read back")
        }
        step("rotate:2")
        AtomicFiles.commitStaged(staged, dataFile)
        dataKey = newKey
        keyVersion = newVersion
        revision = next
        dispatch(EspEvent(name, null, EspEvent.Type.KEY_ROTATED, next, origin))
        step("rotate:3")
        keyRing.update(mapOf(newVersion to KeyRing.State.ACTIVE, oldVersion to KeyRing.State.RETIRED))
        step("rotate:4")
        keyRing.update(remove = setOf(oldVersion))
        RotationResult(next, newVersion)
    }

    /**
     * Imports [request] in one verified commit: the merged store is written to
     * a staged file, decrypted again, every migrated value compared with the
     * digest the source computed, and only then renamed into place. The
     * migration is recorded in the same write, so a second call for the same
     * source reports [MigrationOutcome.alreadyMigrated] unless forced. A crash
     * at any point leaves the target as it was.
     */
    fun migrate(request: MigrationRequest, origin: String?): MigrationOutcome = synchronized(lock) {
        ensureOpen()
        if (request.source in migrations && !request.force) {
            return MigrationOutcome(revision, emptyList(), emptyList(), alreadyMigrated = true)
        }
        if (request.digests.keys != request.entries.keys) {
            throw EspException.VerificationFailed("digests do not cover the migrated entries")
        }
        if (request.policy == ConflictPolicy.FAIL && entries.isNotEmpty()) {
            throw EspException.Conflict("the target store already holds ${entries.size} entries")
        }
        val next = revision + 1
        val merged = LinkedHashMap(entries)
        val migrated = ArrayList<String>()
        val skipped = ArrayList<String>()
        for ((key, value) in request.entries) {
            if (key in entries && request.policy == ConflictPolicy.KEEP_TARGET) {
                skipped.add(key)
            } else {
                merged[key] = value.copy(revision = next)
                migrated.add(key)
            }
        }
        val nextMigrations = migrations + (request.source to request.id)
        val nextTombstones = tombstones - migrated.toSet()
        val plaintext = Payload.encode(PayloadContents(merged, nextTombstones, horizon, nextMigrations))
        val staged = AtomicFiles.writeStaged(dataFile, Envelope.seal(dataKey, keyVersion, next, name, plaintext))
        step("migrate:1")
        val readBack = Payload.decodeContents(Envelope.open(staged.readBytes(), name) { dataKey }.plaintext)
        for (key in migrated) {
            val value = readBack.entries[key]
            if (value == null || ValueDigest.of(value) != request.digests[key]) {
                staged.delete()
                throw EspException.VerificationFailed("migrated value did not verify")
            }
        }
        step("migrate:2")
        AtomicFiles.commitStaged(staged, dataFile)
        val existed = entries.keys
        entries = merged
        tombstones = nextTombstones
        migrations = nextMigrations
        revision = next
        for (key in migrated) {
            dispatch(EspEvent(name, key, if (key in existed) EspEvent.Type.UPDATED else EspEvent.Type.CREATED, next, origin))
        }
        dispatch(EspEvent(name, null, EspEvent.Type.MIGRATION_COMPLETED, next, origin))
        MigrationOutcome(next, migrated, skipped, alreadyMigrated = false)
    }

    /** The data-key version currently in use. */
    fun keyVersion(): Int = synchronized(lock) { ensureOpen(); keyVersion }

    private fun dispatch(event: EspEvent) {
        for (listener in listeners) listener(event)
    }

    // ---- convenience API for native app code (origin "native") ---------------

    // Values migrated from 1.x without a type hint (LEGACY_STRING) are read
    // with 1.x's coercions, as the Dart facades do.
    private fun scalar(key: String, type: ValueType): String? =
        get(key)?.takeIf { it.type == type || it.type == ValueType.LEGACY_STRING }?.value

    fun getString(key: String): String? = scalar(key, ValueType.STRING)

    fun getLong(key: String): Long? = scalar(key, ValueType.INTEGER)?.toLongOrNull()

    fun getDouble(key: String): Double? = scalar(key, ValueType.DECIMAL)?.toDoubleOrNull()

    fun getBoolean(key: String): Boolean? = scalar(key, ValueType.BOOLEAN)?.let { it == "true" }

    fun getStringList(key: String): List<String>? = get(key)?.takeIf { it.type == ValueType.STRING_LIST }?.list

    fun putString(key: String, value: String) = putAll(mapOf(key to StoredValue.string(value)), NATIVE_ORIGIN)

    fun putLong(key: String, value: Long) = putAll(mapOf(key to StoredValue.integer(value)), NATIVE_ORIGIN)

    fun putDouble(key: String, value: Double) = putAll(mapOf(key to StoredValue.decimal(value)), NATIVE_ORIGIN)

    fun putBoolean(key: String, value: Boolean) = putAll(mapOf(key to StoredValue.boolean(value)), NATIVE_ORIGIN)

    fun putStringList(key: String, value: List<String>) =
        putAll(mapOf(key to StoredValue.stringList(value)), NATIVE_ORIGIN)

    fun remove(key: String) = removeAll(listOf(key), clear = false, origin = NATIVE_ORIGIN)

    fun clear() = removeAll(emptyList(), clear = true, origin = NATIVE_ORIGIN)

    companion object {
        const val DEFAULT_STORE = "default"
        const val NATIVE_ORIGIN = "native"
        internal const val DIRECTORY = "encrypt_shared_preferences"

        /** Removals remembered for reconciliation; older ones move the horizon. */
        internal const val MAX_TOMBSTONES = 1024

        private val stores = ConcurrentHashMap<String, EspStore>()
        private val listeners = CopyOnWriteArraySet<(EspEvent) -> Unit>()

        /** True when the native backend can run on this device (API 23+). */
        val isSupported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M

        /**
         * The process-wide store named [name], shared with every Flutter engine.
         * Throws [EspException.Unavailable] below API 23.
         */
        @JvmStatic
        @JvmOverloads
        fun get(context: Context, name: String = DEFAULT_STORE): EspStore {
            if (!isSupported) {
                throw EspException.Unavailable(
                    "Android API ${Build.VERSION.SDK_INT}; the native backend needs API 23")
            }
            return stores.getOrPut(name) {
                val directory = File(context.applicationContext.noBackupFilesDir, DIRECTORY)
                EspStore(name, directory, KeystoreKeyWrapper("esp.$name.kek"))
            }
        }

        /** Receives events from every store in this process. */
        fun addListener(listener: (EspEvent) -> Unit) {
            listeners.add(listener)
        }

        fun removeListener(listener: (EspEvent) -> Unit) {
            listeners.remove(listener)
        }

        /** Test hook: a store backed by [wrapper] in [directory], not registered. */
        internal fun forTesting(name: String, directory: File, wrapper: KeyWrapper) =
            EspStore(name, directory, wrapper)
    }
}
