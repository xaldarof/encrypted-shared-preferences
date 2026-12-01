package io.github.xaldarof.encrypt_shared_preferences.core

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.security.SecureRandom

/**
 * The data keys (DEKs) of one store, each wrapped by the store's KEK, kept
 * in `<store>.keys`. Versions let a later key rotation keep older keys
 * readable until every value has moved; today there is one active key.
 */
internal class KeyRing(private val file: File, private val wrapper: KeyWrapper) {
    enum class State(val text: String) {
        ACTIVE("active"),
        /** Created by a rotation that has not committed yet. */
        PENDING("pending"),
        /** Replaced by a committed rotation; deleted on the next open. */
        RETIRED("retired");

        companion object {
            fun of(text: String) = values().firstOrNull { it.text == text }
                ?: throw EspException.KeyUnavailable("keyring has an unknown key state")
        }
    }

    class Item(val version: Int, val state: State, val wrapped: ByteArray)

    fun exists(): Boolean = file.exists()

    /** Creates a fresh KEK and DEK version 1. Returns the DEK. */
    fun create(): ByteArray {
        wrapper.create()
        val dataKey = newDataKey()
        write(listOf(Item(1, State.ACTIVE, wrapper.wrap(dataKey))))
        return dataKey
    }

    /** Adds a new DEK as [State.PENDING] under [version]. Returns the DEK. */
    fun addPending(version: Int): ByteArray {
        val dataKey = newDataKey()
        write(items().filter { it.version != version } + Item(version, State.PENDING, wrapper.wrap(dataKey)))
        return dataKey
    }

    /** Applies [states] to existing items and drops the versions in [remove]. */
    fun update(states: Map<Int, State> = emptyMap(), remove: Set<Int> = emptySet()) {
        write(items().filter { it.version !in remove }.map { Item(it.version, states[it.version] ?: it.state, it.wrapped) })
    }

    /** Unwraps the DEK with [version]; throws [EspException.KeyUnavailable]. */
    fun unwrap(version: Int): ByteArray {
        if (!wrapper.exists()) throw EspException.KeyUnavailable("keystore key is missing")
        val item = items().firstOrNull { it.version == version }
            ?: throw EspException.KeyUnavailable("data key version $version is missing")
        return wrapper.unwrap(item.wrapped)
    }

    fun delete() {
        wrapper.delete()
        AtomicFiles.delete(file)
    }

    fun items(): List<Item> {
        val bytes = AtomicFiles.read(file) ?: throw EspException.KeyUnavailable("keyring is missing")
        try {
            val root = JSONObject(String(bytes, Charsets.UTF_8))
            val keys = root.getJSONArray("keys")
            return (0 until keys.length()).map {
                val item = keys.getJSONObject(it)
                Item(item.getInt("version"), State.of(item.getString("state")), Hex.decode(item.getString("wrapped")))
            }
        } catch (e: JSONException) {
            throw EspException.KeyUnavailable("keyring is unreadable", e)
        } catch (e: IllegalArgumentException) {
            throw EspException.KeyUnavailable("keyring is unreadable", e)
        }
    }

    private fun newDataKey() = ByteArray(32).also { SecureRandom().nextBytes(it) }

    private fun write(items: List<Item>) {
        val keys = JSONArray()
        for (item in items) {
            keys.put(JSONObject()
                .put("version", item.version)
                .put("state", item.state.text)
                .put("wrapped", Hex.encode(item.wrapped)))
        }
        AtomicFiles.write(file, JSONObject().put("v", 1).put("keys", keys).toString()
            .toByteArray(Charsets.UTF_8))
    }
}

/** Hex instead of Base64: java.util.Base64 needs API 26, android.util.Base64 is absent in JVM tests. */
internal object Hex {
    private const val DIGITS = "0123456789abcdef"

    fun encode(bytes: ByteArray): String {
        val out = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xff
            out.append(DIGITS[v ushr 4]).append(DIGITS[v and 0x0f])
        }
        return out.toString()
    }

    fun decode(text: String): ByteArray {
        require(text.length % 2 == 0) { "odd length" }
        return ByteArray(text.length / 2) {
            val hi = Character.digit(text[it * 2], 16)
            val lo = Character.digit(text[it * 2 + 1], 16)
            require(hi >= 0 && lo >= 0) { "not hex" }
            ((hi shl 4) or lo).toByte()
        }
    }
}
