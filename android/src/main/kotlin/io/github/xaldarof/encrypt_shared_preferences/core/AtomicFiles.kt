package io.github.xaldarof.encrypt_shared_preferences.core

import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Whole-file writes that either fully happen or not at all: the bytes go to
 * a temporary file in the same directory, are synced to disk, and replace the
 * target with a single rename.
 */
internal object AtomicFiles {
    fun read(file: File): ByteArray? = try {
        if (file.exists()) file.readBytes() else null
    } catch (e: IOException) {
        throw EspException.Io("cannot read ${file.name}", e)
    }

    fun write(file: File, bytes: ByteArray) {
        val tmp = File(file.parentFile, file.name + ".tmp")
        try {
            file.parentFile?.mkdirs()
            FileOutputStream(tmp).use { out ->
                out.write(bytes)
                out.fd.sync()
            }
            if (!tmp.renameTo(file)) throw IOException("rename failed")
        } catch (e: IOException) {
            tmp.delete()
            throw EspException.Io("cannot write ${file.name}", e)
        }
    }

    /**
     * Writes [bytes] next to [file] without replacing it, so they can be
     * checked before [commitStaged] makes them current.
     */
    fun writeStaged(file: File, bytes: ByteArray): File {
        val tmp = File(file.parentFile, file.name + ".tmp")
        try {
            FileOutputStream(tmp).use { out ->
                out.write(bytes)
                out.fd.sync()
            }
        } catch (e: IOException) {
            tmp.delete()
            throw EspException.Io("cannot write ${file.name}", e)
        }
        return tmp
    }

    fun commitStaged(staged: File, file: File) {
        if (!staged.renameTo(file)) {
            staged.delete()
            throw EspException.Io("cannot replace ${file.name}")
        }
    }

    /** Removes a temporary file left by an interrupted [write]. */
    fun discardPartialWrite(file: File) {
        File(file.parentFile, file.name + ".tmp").delete()
    }

    fun delete(file: File) {
        if (file.exists() && !file.delete()) throw EspException.Io("cannot delete ${file.name}")
    }
}
