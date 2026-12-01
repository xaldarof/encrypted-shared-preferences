package io.github.xaldarof.encrypt_shared_preferences.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertContentEquals

/**
 * Cross-checks against the Dart implementation. [DART_PAYLOAD] and
 * [DART_ENVELOPE] were produced by `lib/src/format` with key 00..1f and
 * nonce 00..0b; both sides must agree byte for byte.
 */
class EnvelopeTest {
    private val key = ByteArray(32) { it.toByte() }
    private val nonce = ByteArray(12) { it.toByte() }

    companion object {
        const val DART_PAYLOAD =
            "{\"v\":1,\"e\":{\"token\":{\"t\":\"s\",\"v\":\"a/b \\\"q\\\" ü\",\"r\":3}," +
                "\"count\":{\"t\":\"i\",\"v\":\"42\",\"r\":4},\"ratio\":{\"t\":\"d\",\"v\":\"1.5\",\"r\":5}," +
                "\"flag\":{\"t\":\"b\",\"v\":\"true\",\"r\":5},\"tags\":{\"t\":\"l\",\"v\":[\"x\",\"\"],\"r\":5}}}"
        const val DART_ENVELOPE =
            "455350320201000000010000000000000005000102030405060708090a0b3c20a039ffd4ee39e863adf093" +
                "9d1706e6b8a50e8b592b5e024596a7314b76903b32cfd3cde14eba05f85dcd4b3b0a14cc2b42b769ab8ff8" +
                "5cf85f776cc1cf95d248e440f1b8044d3e228854cdbb3cca14a8bb404c572e44df8fffb8119f9bb7b0da2d" +
                "c49e63ac38b23e4890725710518f454e8991e71faf30d375abee87092c812922b296ede9312acd6ad71fe0" +
                "6eb6448186171933e168b66a955bd8a68889e0b5a46ecb8bee44850fffd6fdf6a481c6ecb200a78951e149" +
                "fdb2e54bf0ca8e6ef7dfaf1bbfa3d4ae196e7681029103e0"
    }

    @Test
    fun `seal matches the Dart implementation byte for byte`() {
        val sealed = Envelope.seal(key, 1, 5, "default", DART_PAYLOAD.toByteArray(Charsets.UTF_8), nonce)
        assertEquals(DART_ENVELOPE, Hex.encode(sealed))
    }

    @Test
    fun `opens a Dart envelope and decodes its payload`() {
        val opened = Envelope.open(Hex.decode(DART_ENVELOPE), "default") { key }
        assertEquals(5, opened.header.revision)
        assertEquals(1, opened.header.keyVersion)
        val entries = Payload.decode(opened.plaintext)
        assertEquals(StoredValue.string("a/b \"q\" ü", 3), entries["token"])
        assertEquals(StoredValue.integer(42, 4), entries["count"])
        assertEquals(StoredValue.decimal(1.5, 5), entries["ratio"])
        assertEquals(StoredValue.boolean(true, 5), entries["flag"])
        assertEquals(StoredValue.stringList(listOf("x", ""), 5), entries["tags"])
    }

    @Test
    fun `any modified byte fails`() {
        val data = Hex.decode(DART_ENVELOPE)
        for (i in 6 until data.size) {
            val copy = data.copyOf().also { it[i] = (it[i].toInt() xor 1).toByte() }
            assertFailsWith<EspException.Corrupted>("byte $i") { Envelope.open(copy, "default") { key } }
        }
    }

    @Test
    fun `wrong store name and unsupported version are rejected`() {
        val data = Hex.decode(DART_ENVELOPE)
        assertFailsWith<EspException.Corrupted> { Envelope.open(data, "other") { key } }
        val newer = data.copyOf().also { it[4] = 3 }
        assertFailsWith<EspException.Format> { Envelope.open(newer, "default") { key } }
    }

    @Test
    fun `random nonces differ`() {
        val a = Envelope.seal(key, 1, 1, "s", ByteArray(0))
        val b = Envelope.seal(key, 1, 1, "s", ByteArray(0))
        assertEquals(false, a.copyOfRange(18, 30).contentEquals(b.copyOfRange(18, 30)))
    }

    @Test
    fun `payload round-trips and refuses unknown types`() {
        val values = mapOf(
            "s" to StoredValue.string("", 1),
            "d" to StoredValue.decimal(Double.NaN, 2),
            "l" to StoredValue.stringList(emptyList(), 3),
        )
        assertEquals(values, Payload.decode(Payload.encode(values)))
        assertFailsWith<EspException.Format> {
            Payload.decode("{\"v\":1,\"e\":{\"k\":{\"t\":\"x\",\"v\":\"1\",\"r\":1}}}".toByteArray())
        }
        assertFailsWith<EspException.Format> { Payload.decode("{\"v\":2,\"e\":{}}".toByteArray()) }
        assertFailsWith<EspException.Corrupted> { Payload.decode("nope".toByteArray()) }
    }

    @Test
    fun `hex round-trips`() {
        val bytes = ByteArray(256) { it.toByte() }
        assertContentEquals(bytes, Hex.decode(Hex.encode(bytes)))
    }

    @Test
    fun `prints a Kotlin payload for the Dart cross-check`() {
        val payload = Payload.encode(linkedMapOf(
            "path" to StoredValue.string("a/b", 1),
            "n" to StoredValue.integer(-7, 2),
            "big" to StoredValue.decimal(1.0E7, 2),
        ))
        println("KOTLIN_PAYLOAD " + String(payload, Charsets.UTF_8))
    }
}
