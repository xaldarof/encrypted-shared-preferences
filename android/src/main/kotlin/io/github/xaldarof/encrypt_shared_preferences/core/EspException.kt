package io.github.xaldarof.encrypt_shared_preferences.core

/**
 * Failures of the native store. [code] is sent to Dart unchanged and mapped
 * to a typed exception there. Messages never contain values or key material.
 */
sealed class EspException(val code: String, message: String, cause: Throwable? = null) :
    Exception(message, cause) {

    /** Data exists but its key is missing or invalidated. Data is kept. */
    class KeyUnavailable(message: String, cause: Throwable? = null) :
        EspException("key-unavailable", message, cause)

    /** Authentication failed or the file is malformed. Data is kept. */
    class Corrupted(message: String, cause: Throwable? = null) :
        EspException("corrupted", message, cause)

    /** Written by a newer format this release does not understand. Data is kept. */
    class Format(message: String) : EspException("format", message)

    /** The backend cannot run on this device. */
    class Unavailable(message: String) : EspException("unavailable", message)

    /** A migration found data in the target and the policy forbids merging. */
    class Conflict(message: String) : EspException("conflict", message)

    /** A staged write did not decrypt to what was meant to be written. */
    class VerificationFailed(message: String) : EspException("verification-failed", message)

    /** A file could not be read or written. */
    class Io(message: String, cause: Throwable? = null) : EspException("io", message, cause)
}
