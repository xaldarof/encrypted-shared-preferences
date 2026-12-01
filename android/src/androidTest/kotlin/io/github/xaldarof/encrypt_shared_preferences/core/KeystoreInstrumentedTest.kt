package io.github.xaldarof.encrypt_shared_preferences.core

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.SecureRandom

/** Runs against the device's real AndroidKeyStore. */
@RunWith(AndroidJUnit4::class)
class KeystoreInstrumentedTest {
    private val alias = "esp.instrumented-test.kek"
    private lateinit var dir: File

    @Before
    fun setUp() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        dir = File(context.noBackupFilesDir, "esp-instrumented-test").apply { deleteRecursively() }
        KeystoreKeyWrapper(alias).delete()
    }

    @After
    fun tearDown() {
        KeystoreKeyWrapper(alias).delete()
        dir.deleteRecursively()
    }

    @Test
    fun wrapsAndUnwrapsWithAFreshIvEachTime() {
        val wrapper = KeystoreKeyWrapper(alias)
        wrapper.create()
        assertTrue(wrapper.exists())
        val dek = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val a = wrapper.wrap(dek)
        val b = wrapper.wrap(dek)
        assertFalse(a.copyOfRange(0, 12).contentEquals(b.copyOfRange(0, 12)))
        assertArrayEquals(dek, wrapper.unwrap(a))
        assertArrayEquals(dek, wrapper.unwrap(b))
        assertNotNull("security level should be known", wrapper.isHardwareBacked())
    }

    @Test
    fun deletedKeyIsReportedAsKeyUnavailable() {
        val wrapper = KeystoreKeyWrapper(alias)
        wrapper.create()
        val wrapped = wrapper.wrap(ByteArray(32))
        wrapper.delete()
        assertFalse(wrapper.exists())
        try {
            wrapper.unwrap(wrapped)
            fail("expected KeyUnavailable")
        } catch (e: EspException.KeyUnavailable) {
            // expected
        }
    }

    @Test
    fun replacedKeyCannotUnwrapOldData() {
        val wrapper = KeystoreKeyWrapper(alias)
        wrapper.create()
        val wrapped = wrapper.wrap(ByteArray(32))
        wrapper.create()
        try {
            wrapper.unwrap(wrapped)
            fail("expected KeyUnavailable")
        } catch (e: EspException.KeyUnavailable) {
            // expected
        }
    }

    @Test
    fun storePersistsAcrossInstancesAndDetectsKeyLoss() {
        EspStore.forTesting("t", dir, KeystoreKeyWrapper(alias)).apply {
            open()
            putString("token", "abc")
            putStringList("tags", listOf("a", "b"))
        }
        val reopened = EspStore.forTesting("t", dir, KeystoreKeyWrapper(alias))
        assertEquals("abc", reopened.getString("token"))
        assertEquals(listOf("a", "b"), reopened.getStringList("tags"))

        val plaintextOnDisk = String(File(dir, "t.esp2").readBytes(), Charsets.ISO_8859_1)
        assertFalse(plaintextOnDisk.contains("abc"))
        assertFalse(plaintextOnDisk.contains("token"))

        KeystoreKeyWrapper(alias).delete()
        val afterLoss = EspStore.forTesting("t", dir, KeystoreKeyWrapper(alias))
        try {
            afterLoss.open()
            fail("expected KeyUnavailable")
        } catch (e: EspException.KeyUnavailable) {
            // expected; the file must still be there
        }
        assertTrue(File(dir, "t.esp2").exists())
        afterLoss.reset("test")
        assertTrue(afterLoss.keys().isEmpty())
    }
}
