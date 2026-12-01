package io.github.xaldarof.encrypt_shared_preferences.core

import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Ciphertext format v2, byte-compatible with `lib/src/format/envelope_v2.dart`.
 *
 * ```
 * offset bytes field
 *  0     4     magic "ESP2"
 *  4     1     format version (2)
 *  5     1     algorithm id (1 = AES-256-GCM)
 *  6     4     key version, uint32 big-endian
 * 10     8     store revision, uint64 big-endian
 * 18    12     nonce
 * 30     n     ciphertext
 * 30+n  16     GCM tag
 * ```
 *
 * The associated data is bytes 0-29 followed by the UTF-8 store name.
 */
object Envelope {
    private val MAGIC = byteArrayOf(0x45, 0x53, 0x50, 0x32)
    const val FORMAT_VERSION: Byte = 2
    const val ALGORITHM_AES_GCM: Byte = 1
    const val NONCE_LENGTH = 12
    const val TAG_LENGTH = 16
    const val HEADER_LENGTH = 18 + NONCE_LENGTH

    private val random = SecureRandom()

    class Header(val keyVersion: Int, val revision: Long)

    class Opened(val header: Header, val plaintext: ByteArray)

    fun seal(
        key: ByteArray,
        keyVersion: Int,
        revision: Long,
        storeName: String,
        plaintext: ByteArray,
        nonce: ByteArray = ByteArray(NONCE_LENGTH).also { random.nextBytes(it) },
    ): ByteArray {
        require(nonce.size == NONCE_LENGTH)
        require(revision >= 0)
        val header = ByteBuffer.allocate(HEADER_LENGTH)
            .put(MAGIC)
            .put(FORMAT_VERSION)
            .put(ALGORITHM_AES_GCM)
            .putInt(keyVersion)
            .putLong(revision)
            .put(nonce)
            .array()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(TAG_LENGTH * 8, nonce),
        )
        cipher.updateAAD(aad(header, storeName))
        return header + cipher.doFinal(plaintext)
    }

    fun readHeader(data: ByteArray): Header {
        if (data.size < HEADER_LENGTH) throw EspException.Corrupted("envelope is truncated")
        for (i in MAGIC.indices) {
            if (data[i] != MAGIC[i]) throw EspException.Format("not an ESP2 envelope")
        }
        if (data[4] != FORMAT_VERSION) {
            throw EspException.Format("format version ${data[4]} is not supported by this release")
        }
        if (data[5] != ALGORITHM_AES_GCM) {
            throw EspException.Format("algorithm ${data[5]} is not supported")
        }
        val buffer = ByteBuffer.wrap(data)
        return Header(keyVersion = buffer.getInt(6), revision = buffer.getLong(10))
    }

    fun open(data: ByteArray, storeName: String, keyFor: (Int) -> ByteArray): Opened {
        val header = readHeader(data)
        if (data.size < HEADER_LENGTH + TAG_LENGTH) {
            throw EspException.Corrupted("envelope is truncated")
        }
        val key = keyFor(header.keyVersion)
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                SecretKeySpec(key, "AES"),
                GCMParameterSpec(TAG_LENGTH * 8, data, 18, NONCE_LENGTH),
            )
            cipher.updateAAD(aad(data.copyOfRange(0, HEADER_LENGTH), storeName))
            val plaintext = cipher.doFinal(data, HEADER_LENGTH, data.size - HEADER_LENGTH)
            return Opened(header, plaintext)
        } catch (e: AEADBadTagException) {
            throw EspException.Corrupted(
                "authentication failed: wrong key, wrong store or modified data", e)
        }
    }

    private fun aad(header: ByteArray, storeName: String): ByteArray =
        header.copyOfRange(0, HEADER_LENGTH) + storeName.toByteArray(Charsets.UTF_8)
}
