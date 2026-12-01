package io.github.xaldarof.encrypt_shared_preferences.core

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Mirrors `ValueType` in `lib/src/format/payload.dart`. */
enum class ValueType(val tag: String) {
    STRING("s"),
    INTEGER("i"),
    DECIMAL("d"),
    BOOLEAN("b"),
    STRING_LIST("l"),

    /** A migrated 1.x value of unknown type, read with 1.x's coercions. */
    LEGACY_STRING("g");

    companion object {
        fun fromTag(tag: String): ValueType =
            values().firstOrNull { it.tag == tag }
                ?: throw EspException.Format("unknown value type \"$tag\"")
    }
}

/**
 * One stored value. Scalars are kept in their Dart `toString()` form in
 * [value]; string lists in [list].
 */
data class StoredValue(
    val type: ValueType,
    val value: String?,
    val list: List<String>?,
    val revision: Long,
) {
    init {
        require((type == ValueType.STRING_LIST) == (list != null))
        require((type == ValueType.STRING_LIST) == (value == null))
    }

    /**
     * True when [other] holds the same type and value, ignoring revision.
     * Decimals compare by value: Kotlin and Dart format some doubles
     * differently ("1.0E7" and "10000000.0") but both parse either form.
     */
    fun sameContent(other: StoredValue?): Boolean {
        if (other == null || other.type != type) return false
        if (type == ValueType.DECIMAL) {
            val a = value!!.toDoubleOrNull()
            val b = other.value!!.toDoubleOrNull()
            return a != null && b != null && a.toRawBits() == b.toRawBits()
        }
        return other.value == value && other.list == list
    }

    companion object {
        fun string(value: String, revision: Long = 0) =
            StoredValue(ValueType.STRING, value, null, revision)

        fun integer(value: Long, revision: Long = 0) =
            StoredValue(ValueType.INTEGER, value.toString(), null, revision)

        fun boolean(value: Boolean, revision: Long = 0) =
            StoredValue(ValueType.BOOLEAN, value.toString(), null, revision)

        fun legacyString(value: String, revision: Long = 0) =
            StoredValue(ValueType.LEGACY_STRING, value, null, revision)

        fun stringList(value: List<String>, revision: Long = 0) =
            StoredValue(ValueType.STRING_LIST, null, value.toList(), revision)

        /**
         * Non-finite values use Dart's spellings ("NaN", "Infinity",
         * "-Infinity") so Dart's double.parse accepts them; finite values use
         * Kotlin's formatting, which Dart also parses.
         */
        fun decimal(value: Double, revision: Long = 0) =
            StoredValue(ValueType.DECIMAL, dartDoubleToString(value), null, revision)

        internal fun dartDoubleToString(value: Double): String = when {
            value.isNaN() -> "NaN"
            value == Double.POSITIVE_INFINITY -> "Infinity"
            value == Double.NEGATIVE_INFINITY -> "-Infinity"
            else -> value.toString()
        }
    }
}

/** A decoded payload: entries plus change history for reconciliation. */
data class PayloadContents(
    val entries: Map<String, StoredValue>,
    /** Removed keys and the revision that removed them, newer than [horizon]. */
    val tombstones: Map<String, Long> = emptyMap(),
    /** History before this revision is gone; `changesSince` older than it is incomplete. */
    val horizon: Long = 0,
    /** Completed migrations: source name to migration id. */
    val migrations: Map<String, String> = emptyMap(),
)

/**
 * Plaintext inside an envelope: UTF-8 JSON of the form
 * `{"v":1,"e":{"<key>":{"t":"s","v":"...","r":3}},"x":{"<key>":4},"h":0}`,
 * the same codec as `PayloadCodec` in Dart. `x` (tombstones) and `h`
 * (horizon) are optional; readers that do not know them ignore them. Unknown
 * versions and types are refused, never skipped.
 */
object Payload {
    const val VERSION = 1

    fun encode(contents: PayloadContents): ByteArray {
        val root = JSONObject(String(encode(contents.entries), Charsets.UTF_8))
        if (contents.tombstones.isNotEmpty()) {
            val x = JSONObject()
            for ((key, revision) in contents.tombstones) x.put(key, revision)
            root.put("x", x)
        }
        if (contents.horizon > 0) root.put("h", contents.horizon)
        if (contents.migrations.isNotEmpty()) {
            val m = JSONObject()
            for ((source, id) in contents.migrations) m.put(source, id)
            root.put("m", m)
        }
        return root.toString().toByteArray(Charsets.UTF_8)
    }

    fun decodeContents(bytes: ByteArray): PayloadContents {
        val entries = decode(bytes)
        val root = JSONObject(String(bytes, Charsets.UTF_8))
        val tombstones = LinkedHashMap<String, Long>()
        root.optJSONObject("x")?.let { x ->
            val names = x.keys()
            while (names.hasNext()) {
                val key = names.next()
                tombstones[key] = (x.opt(key) as? Number)?.toLong()
                    ?: throw EspException.Corrupted("malformed tombstone")
            }
        }
        val horizon = (root.opt("h") as? Number)?.toLong() ?: 0L
        val migrations = LinkedHashMap<String, String>()
        root.optJSONObject("m")?.let { m ->
            val names = m.keys()
            while (names.hasNext()) {
                val source = names.next()
                migrations[source] = m.opt(source) as? String
                    ?: throw EspException.Corrupted("malformed migration record")
            }
        }
        return PayloadContents(entries, tombstones, horizon, migrations)
    }

    fun encode(entries: Map<String, StoredValue>): ByteArray {
        val e = JSONObject()
        for ((key, entry) in entries) {
            val item = JSONObject()
                .put("t", entry.type.tag)
                .put("r", entry.revision)
            if (entry.list != null) item.put("v", JSONArray(entry.list)) else item.put("v", entry.value)
            e.put(key, item)
        }
        return JSONObject().put("v", VERSION).put("e", e).toString().toByteArray(Charsets.UTF_8)
    }

    fun decode(bytes: ByteArray): Map<String, StoredValue> {
        val root = try {
            JSONObject(String(bytes, Charsets.UTF_8))
        } catch (e: JSONException) {
            throw EspException.Corrupted("payload is not a JSON object", e)
        }
        val version = root.opt("v")
        if (version !is Int || version != VERSION) {
            throw EspException.Format("payload version $version is not supported by this release")
        }
        val e = root.optJSONObject("e") ?: throw EspException.Corrupted("payload has no entries")
        val result = LinkedHashMap<String, StoredValue>()
        val names = e.keys()
        while (names.hasNext()) {
            val key = names.next()
            val item = e.optJSONObject(key) ?: throw EspException.Corrupted("malformed entry")
            val tag = item.opt("t") as? String ?: throw EspException.Corrupted("malformed entry")
            val revision = when (val r = item.opt("r")) {
                is Int -> r.toLong()
                is Long -> r
                else -> throw EspException.Corrupted("malformed entry")
            }
            val type = ValueType.fromTag(tag)
            val raw = item.opt("v")
            result[key] = if (type == ValueType.STRING_LIST) {
                val array = raw as? JSONArray ?: throw EspException.Corrupted("malformed list entry")
                val list = ArrayList<String>(array.length())
                for (i in 0 until array.length()) {
                    list.add(array.opt(i) as? String
                        ?: throw EspException.Corrupted("malformed list entry"))
                }
                StoredValue(type, null, list, revision)
            } else {
                StoredValue(type, raw as? String ?: throw EspException.Corrupted("malformed entry"),
                    null, revision)
            }
        }
        return result
    }
}

/**
 * SHA-256 of a value's canonical form, computed identically in Dart, Kotlin
 * and Swift to verify migrated data: the UTF-8 type tag, a 0 byte, then the
 * UTF-8 scalar, or for a list each item as a 4-byte big-endian length and its
 * UTF-8 bytes. Lower-case hex.
 */
object ValueDigest {
    fun of(value: StoredValue): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        digest.update(value.type.tag.toByteArray(Charsets.UTF_8))
        digest.update(0)
        if (value.list != null) {
            for (item in value.list) {
                val bytes = item.toByteArray(Charsets.UTF_8)
                digest.update(java.nio.ByteBuffer.allocate(4).putInt(bytes.size).array())
                digest.update(bytes)
            }
        } else {
            digest.update(value.value!!.toByteArray(Charsets.UTF_8))
        }
        return Hex.encode(digest.digest())
    }
}
