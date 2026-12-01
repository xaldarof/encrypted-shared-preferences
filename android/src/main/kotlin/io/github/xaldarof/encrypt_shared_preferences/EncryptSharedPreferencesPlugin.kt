package io.github.xaldarof.encrypt_shared_preferences

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.github.xaldarof.encrypt_shared_preferences.core.EspEvent
import io.github.xaldarof.encrypt_shared_preferences.core.EspException
import io.github.xaldarof.encrypt_shared_preferences.core.EspStore
import io.github.xaldarof.encrypt_shared_preferences.core.ConflictPolicy
import io.github.xaldarof.encrypt_shared_preferences.core.MigrationRequest
import io.github.xaldarof.encrypt_shared_preferences.core.StoredValue
import io.github.xaldarof.encrypt_shared_preferences.core.ValueType

/**
 * Connects one Flutter engine to the process-wide [EspStore]s. Holds no
 * storage or crypto logic: it converts messages and forwards events.
 *
 * Host calls run on a serial background queue (see the Pigeon schema), so
 * calls from one engine are handled in the order they were sent.
 */
class EncryptSharedPreferencesPlugin : FlutterPlugin, EspHostApi {
    private lateinit var context: Context
    private var binding: FlutterPlugin.FlutterPluginBinding? = null
    private val mainThread = Handler(Looper.getMainLooper())

    private val events = object : StorageEventsStreamHandler() {
        private var sink: PigeonEventSink<NativeEvent>? = null
        private val listener: (EspEvent) -> Unit = { event ->
            val message = event.toMessage()
            mainThread.post { sink?.success(message) }
        }

        override fun onListen(p0: Any?, sink: PigeonEventSink<NativeEvent>) {
            this.sink = sink
            EspStore.addListener(listener)
        }

        override fun onCancel(p0: Any?) {
            EspStore.removeListener(listener)
            sink = null
        }

        fun detach() = onCancel(null)
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        context = binding.applicationContext
        EspHostApi.setUp(binding.binaryMessenger, this)
        StorageEventsStreamHandler.register(binding.binaryMessenger, events)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        events.detach()
        EspHostApi.setUp(binding.binaryMessenger, null)
        this.binding = null
    }

    private inline fun <T> mapped(block: () -> T): T = try {
        block()
    } catch (e: EspException) {
        throw EspFlutterError(e.code, e.message)
    }

    private fun store(name: String): EspStore = EspStore.get(context, name)

    override fun capabilities(storeName: String): NativeCapabilities {
        val version = Build.VERSION.SDK_INT.toString()
        if (!EspStore.isSupported) {
            return NativeCapabilities(
                available = false,
                platformVersion = version,
                unavailableReason = "Android API $version; the native backend needs API 23",
            )
        }
        return NativeCapabilities(
            available = true,
            platformVersion = version,
            hardwareBackedKey = try {
                store(storeName).isHardwareBacked()
            } catch (e: Exception) {
                null
            },
        )
    }

    // [options] only affects iOS (Keychain accessibility).
    override fun open(storeName: String, options: NativeOpenOptions): NativeSnapshot = mapped {
        val (revision, entries) = store(storeName).snapshot()
        NativeSnapshot(revision, entries.map { (key, value) -> value.toEntry(key) })
    }

    override fun get(storeName: String, key: String): NativeEntry? = mapped {
        store(storeName)[key]?.toEntry(key)
    }

    override fun keys(storeName: String): List<String> = mapped { store(storeName).keys().toList() }

    override fun putAll(storeName: String, entries: List<NativeEntry>, origin: String): NativeWriteResult =
        mapped {
            val values = LinkedHashMap<String, StoredValue>()
            for (entry in entries) values[entry.key] = entry.toStoredValue()
            store(storeName).putAll(values, origin).toMessage()
        }

    override fun removeAll(storeName: String, keys: List<String>, clear: Boolean, origin: String): NativeWriteResult =
        mapped { store(storeName).removeAll(keys, clear, origin).toMessage() }

    override fun changesSince(storeName: String, sinceRevision: Long): NativeChanges = mapped {
        val result = store(storeName).changesSince(sinceRevision)
        NativeChanges(
            revision = result.revision,
            complete = result.complete,
            changes = result.changes.map {
                NativeChange(it.key, if (it.type == EspEvent.Type.REMOVED) NativeEventType.REMOVED else NativeEventType.UPDATED, it.revision)
            },
        )
    }

    override fun rotateKey(storeName: String, origin: String): NativeRotationResult = mapped {
        val result = store(storeName).rotateKey(origin)
        NativeRotationResult(result.revision, result.keyVersion.toLong())
    }

    override fun migrate(storeName: String, request: NativeMigrationRequest, origin: String): NativeMigrationResult =
        mapped {
            val outcome = store(storeName).migrate(
                MigrationRequest(
                    id = request.id,
                    source = request.source,
                    entries = request.entries.associate { it.key to it.toStoredValue() },
                    digests = request.digests,
                    policy = when (request.policy) {
                        NativeConflictPolicy.FAIL -> ConflictPolicy.FAIL
                        NativeConflictPolicy.KEEP_TARGET -> ConflictPolicy.KEEP_TARGET
                        NativeConflictPolicy.OVERWRITE -> ConflictPolicy.OVERWRITE
                    },
                    force = request.force,
                ),
                origin,
            )
            NativeMigrationResult(outcome.revision, outcome.migratedKeys, outcome.skippedKeys, outcome.alreadyMigrated)
        }

    override fun reset(storeName: String, origin: String) = mapped { store(storeName).reset(origin) }
}

private fun StoredValue.toEntry(key: String) = NativeEntry(
    key = key,
    type = when (type) {
        ValueType.STRING -> NativeValueType.STRING
        ValueType.INTEGER -> NativeValueType.INTEGER
        ValueType.DECIMAL -> NativeValueType.DECIMAL
        ValueType.BOOLEAN -> NativeValueType.BOOLEAN
        ValueType.STRING_LIST -> NativeValueType.STRING_LIST
        ValueType.LEGACY_STRING -> NativeValueType.LEGACY_STRING
    },
    value = value,
    listValue = list,
)

private fun NativeEntry.toStoredValue(): StoredValue {
    val valueType = when (type) {
        NativeValueType.STRING -> ValueType.STRING
        NativeValueType.INTEGER -> ValueType.INTEGER
        NativeValueType.DECIMAL -> ValueType.DECIMAL
        NativeValueType.BOOLEAN -> ValueType.BOOLEAN
        NativeValueType.STRING_LIST -> ValueType.STRING_LIST
        NativeValueType.LEGACY_STRING -> ValueType.LEGACY_STRING
    }
    val list = if (valueType == ValueType.STRING_LIST) {
        listValue ?: throw EspFlutterError("invalid-argument", "list value missing")
    } else null
    val scalar = if (valueType == ValueType.STRING_LIST) null else {
        value ?: throw EspFlutterError("invalid-argument", "value missing")
    }
    return StoredValue(valueType, scalar, list, 0)
}

private fun io.github.xaldarof.encrypt_shared_preferences.core.WriteResult.toMessage() =
    NativeWriteResult(revision, changedKeys, createdKeys)

private fun EspEvent.toMessage() = NativeEvent(
    storeName = storeName,
    key = key,
    type = when (type) {
        EspEvent.Type.CREATED -> NativeEventType.CREATED
        EspEvent.Type.UPDATED -> NativeEventType.UPDATED
        EspEvent.Type.REMOVED -> NativeEventType.REMOVED
        EspEvent.Type.CLEARED -> NativeEventType.CLEARED
        EspEvent.Type.RESET -> NativeEventType.RESET
        EspEvent.Type.KEY_ROTATED -> NativeEventType.KEY_ROTATED
        EspEvent.Type.MIGRATION_COMPLETED -> NativeEventType.MIGRATION_COMPLETED
    },
    revision = revision,
    origin = origin,
)
