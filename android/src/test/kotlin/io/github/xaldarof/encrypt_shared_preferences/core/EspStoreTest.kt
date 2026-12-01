package io.github.xaldarof.encrypt_shared_preferences.core

import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class EspStoreTest {
    private lateinit var dir: File
    private val alias = "test.kek"
    private val events = Collections.synchronizedList(mutableListOf<EspEvent>())
    private val listener: (EspEvent) -> Unit = { events.add(it) }

    private fun store(name: String = "default") =
        EspStore.forTesting(name, dir, SoftwareKeyWrapper(alias)).also { it.open() }

    private fun dataFile(name: String = "default") = File(dir, "$name.esp2")

    @BeforeTest
    fun setUp() {
        dir = Files.createTempDirectory("esp").toFile()
        SoftwareKeyWrapper.keystore.clear()
        EspStore.addListener(listener)
    }

    @AfterTest
    fun tearDown() {
        EspStore.removeListener(listener)
        dir.deleteRecursively()
    }

    @Test
    fun `first open creates key, keyring and an empty store`() {
        val store = store()
        assertTrue(dataFile().exists())
        assertTrue(File(dir, "default.keys").exists())
        assertTrue(SoftwareKeyWrapper.keystore.containsKey(alias))
        assertEquals(0, store.revision())
        assertTrue(store.keys().isEmpty())
    }

    @Test
    fun `values persist across instances and keep their types`() {
        store().apply {
            putString("s", "  ")
            putLong("i", Long.MAX_VALUE)
            putDouble("d", 0.1)
            putBoolean("b", false)
            putStringList("l", listOf("a", ""))
        }
        val reopened = store()
        assertEquals("  ", reopened.getString("s"))
        assertEquals(Long.MAX_VALUE, reopened.getLong("i"))
        assertEquals(0.1, reopened.getDouble("d"))
        assertEquals(false, reopened.getBoolean("b"))
        assertEquals(listOf("a", ""), reopened.getStringList("l"))
        assertNull(reopened.getString("i"), "typed getters do not coerce")
        assertEquals(5, reopened.revision())
    }

    @Test
    fun `the data file holds no plaintext`() {
        store().putString("secret-name", "secret-value")
        val text = String(dataFile().readBytes(), Charsets.ISO_8859_1)
        assertFalse(text.contains("secret"))
    }

    @Test
    fun `each commit adds one revision and unchanged writes commit nothing`() {
        val store = store()
        val first = store.putAll(mapOf("a" to StoredValue.string("1"), "b" to StoredValue.string("2")), "o")
        assertEquals(1, first.revision)
        assertEquals(listOf("a", "b"), first.createdKeys)
        val same = store.putString("a", "1")
        assertEquals(1, same.revision)
        assertTrue(same.changedKeys.isEmpty())
        val update = store.putAll(mapOf("a" to StoredValue.string("1"), "b" to StoredValue.string("3")), "o")
        assertEquals(2, update.revision)
        assertEquals(listOf("b"), update.changedKeys)
        assertTrue(update.createdKeys.isEmpty())
        assertEquals(2, store()[("b")]!!.revision)
    }

    @Test
    fun `events carry type, revision and origin but no values`() {
        val store = store()
        store.putAll(mapOf("a" to StoredValue.string("x")), "engine:1")
        store.putAll(mapOf("a" to StoredValue.string("y")), "engine:2")
        store.removeAll(listOf("a", "missing"), clear = false, origin = "engine:1")
        store.putString("b", "z")
        store.clear()
        assertEquals(
            listOf(
                EspEvent("default", "a", EspEvent.Type.CREATED, 1, "engine:1"),
                EspEvent("default", "a", EspEvent.Type.UPDATED, 2, "engine:2"),
                EspEvent("default", "a", EspEvent.Type.REMOVED, 3, "engine:1"),
                EspEvent("default", "b", EspEvent.Type.CREATED, 4, "native"),
                EspEvent("default", "b", EspEvent.Type.REMOVED, 5, "native"),
                EspEvent("default", null, EspEvent.Type.CLEARED, 5, "native"),
            ),
            events.toList(),
        )
    }

    @Test
    fun `removing only missing keys commits nothing`() {
        val store = store()
        val result = store.remove("missing")
        assertEquals(0, result.revision)
        assertTrue(events.isEmpty())
    }

    @Test
    fun `missing keyring with data present is key loss and keeps the file`() {
        store().putString("k", "v")
        val before = dataFile().readBytes()
        File(dir, "default.keys").delete()
        assertFailsWith<EspException.KeyUnavailable> { store() }
        assertTrue(before.contentEquals(dataFile().readBytes()))
    }

    @Test
    fun `missing or replaced keystore key is key loss`() {
        store().putString("k", "v")
        SoftwareKeyWrapper.keystore.remove(alias)
        assertFailsWith<EspException.KeyUnavailable> { store() }
        SoftwareKeyWrapper(alias).create() // a different key under the same alias
        assertFailsWith<EspException.KeyUnavailable> { store() }
        assertTrue(dataFile().exists())
    }

    @Test
    fun `modified data is reported as corrupted and kept`() {
        store().putString("k", "v")
        val bytes = dataFile().readBytes()
        bytes[bytes.size - 1] = (bytes[bytes.size - 1].toInt() xor 1).toByte()
        dataFile().writeBytes(bytes)
        assertFailsWith<EspException.Corrupted> { store() }
        assertTrue(bytes.contentEquals(dataFile().readBytes()))
    }

    @Test
    fun `a stale key without data is replaced, not reused`() {
        store().putString("k", "v")
        val oldKey = SoftwareKeyWrapper.keystore[alias]!!.copyOf()
        dataFile().delete()
        val store = store()
        assertTrue(store.keys().isEmpty())
        assertFalse(oldKey.contentEquals(SoftwareKeyWrapper.keystore[alias]!!))
    }

    @Test
    fun `reset recovers from key loss`() {
        store().putString("k", "v")
        SoftwareKeyWrapper.keystore.remove(alias)
        val store = EspStore.forTesting("default", dir, SoftwareKeyWrapper(alias))
        assertFailsWith<EspException.KeyUnavailable> { store.open() }
        store.reset("engine:1")
        assertTrue(store.keys().isEmpty())
        assertEquals(EspEvent.Type.RESET, events.last().type)
        store.putString("k", "new")
        assertEquals("new", store()["k"]!!.value)
    }

    @Test
    fun `a partial write left by a crash is discarded`() {
        store().putString("k", "v")
        File(dir, "default.esp2.tmp").writeBytes(byteArrayOf(1, 2, 3))
        assertEquals("v", store().getString("k"))
        assertFalse(File(dir, "default.esp2.tmp").exists())
    }

    @Test
    fun `stores are isolated from each other`() {
        store("a").putString("k", "1")
        assertNull(store("b").getString("k"))
        File(dir, "b.esp2").delete()
        dataFile("a").copyTo(File(dir, "b.esp2"))
        assertFailsWith<EspException.Corrupted> { store("b") }
    }

    @Test
    fun `concurrent writers lose no updates`() {
        val store = store()
        val pool = Executors.newFixedThreadPool(8)
        val start = CountDownLatch(1)
        repeat(200) { i ->
            pool.execute {
                start.await()
                store.putLong("k$i", i.toLong())
            }
        }
        start.countDown()
        pool.shutdown()
        assertTrue(pool.awaitTermination(30, TimeUnit.SECONDS))
        val reopened = store()
        assertEquals(200, reopened.keys().size)
        assertEquals(200, reopened.revision())
        assertEquals((1L..200L).toList(), events.map { it.revision })
    }
}
