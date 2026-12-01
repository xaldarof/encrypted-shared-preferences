package io.github.xaldarof.encrypt_shared_preferences.core

import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * A [KeyWrapper] for JVM tests. Keys live in [keystore], shared across
 * instances like the real AndroidKeyStore, so tests can delete or replace
 * them to simulate lost or invalidated keys.
 */
class SoftwareKeyWrapper(private val alias: String) : KeyWrapper {
    companion object {
        val keystore = HashMap<String, ByteArray>()
    }

    override fun exists() = alias in keystore

    override fun create() {
        keystore[alias] = ByteArray(32).also { SecureRandom().nextBytes(it) }
    }

    override fun delete() {
        keystore.remove(alias)
    }

    override fun wrap(dataKey: ByteArray): ByteArray {
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key(), "AES"), GCMParameterSpec(128, iv))
        return iv + cipher.doFinal(dataKey)
    }

    override fun unwrap(wrapped: ByteArray): ByteArray = try {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key(), "AES"), GCMParameterSpec(128, wrapped, 0, 12))
        cipher.doFinal(wrapped, 12, wrapped.size - 12)
    } catch (e: AEADBadTagException) {
        throw EspException.KeyUnavailable("data key cannot be unwrapped", e)
    }

    override fun isHardwareBacked(): Boolean = false

    private fun key() = keystore[alias] ?: throw EspException.KeyUnavailable("keystore key is missing")
}
