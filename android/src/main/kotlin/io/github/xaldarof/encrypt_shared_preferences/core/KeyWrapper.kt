package io.github.xaldarof.encrypt_shared_preferences.core

/**
 * Protects data keys with a key-encryption key (KEK) that never leaves its
 * keystore. [KeystoreKeyWrapper] is the production implementation; tests use
 * a software one.
 */
interface KeyWrapper {
    /** True when the KEK exists. */
    fun exists(): Boolean

    /** Creates the KEK, replacing any existing one. */
    fun create()

    /** Deletes the KEK. Data keys wrapped by it become unrecoverable. */
    fun delete()

    /** Encrypts [dataKey]; the result includes everything [unwrap] needs. */
    fun wrap(dataKey: ByteArray): ByteArray

    /**
     * Decrypts a wrapped data key. Throws [EspException.KeyUnavailable] when
     * the KEK is missing or invalidated, or the wrapped key does not match it.
     */
    fun unwrap(wrapped: ByteArray): ByteArray

    /** True when the KEK lives in secure hardware, null when unknown. */
    fun isHardwareBacked(): Boolean?
}
