package io.github.xaldarof.encrypt_shared_preferences.core

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ChangesSinceTest {
    private lateinit var dir: File

    private fun store() = EspStore.forTesting("default", dir, SoftwareKeyWrapper("changes.kek")).also { it.open() }

    @BeforeTest
    fun setUp() {
        dir = Files.createTempDirectory("esp-changes").toFile()
        SoftwareKeyWrapper.keystore.clear()
    }

    @AfterTest
    fun tearDown() {
        dir.deleteRecursively()
    }

    @Test
    fun `reports updates and removals after a revision, oldest first`() {
        val store = store()
        store.putString("a", "1")      // 1
        store.putString("b", "1")      // 2
        store.putString("a", "2")      // 3
        store.remove("b")              // 4
        store.putString("c", "1")      // 5
        val changes = store.changesSince(2)
        assertTrue(changes.complete)
        assertEquals(5, changes.revision)
        assertEquals(
            listOf(
                Change("a", EspEvent.Type.UPDATED, 3),
                Change("b", EspEvent.Type.REMOVED, 4),
                Change("c", EspEvent.Type.UPDATED, 5),
            ),
            changes.changes,
        )
        assertTrue(store.changesSince(5).changes.isEmpty())
    }

    @Test
    fun `history survives reopening`() {
        store().apply {
            putString("a", "1")
            remove("a")
        }
        val changes = store().changesSince(0)
        assertTrue(changes.complete)
        assertEquals(listOf(Change("a", EspEvent.Type.REMOVED, 2)), changes.changes)
    }

    @Test
    fun `recreating a removed key drops its tombstone`() {
        val store = store()
        store.putString("a", "1")
        store.remove("a")
        store.putString("a", "2")
        assertEquals(listOf(Change("a", EspEvent.Type.UPDATED, 3)), store.changesSince(0).changes)
    }

    @Test
    fun `trimmed history makes older requests incomplete`() {
        val store = store()
        val keys = (0..EspStore.MAX_TOMBSTONES + 10).map { "k$it" }
        store.putAll(keys.associateWith { StoredValue.string("v") }, "o")
        for (key in keys) store.remove(key)
        assertFalse(store.changesSince(1).complete)
        val recent = store.changesSince(store.revision() - 5)
        assertTrue(recent.complete)
        assertEquals(5, recent.changes.size)
    }

    @Test
    fun `reset keeps revisions increasing, even after key loss`() {
        val first = store()
        first.putString("a", "1")
        first.putString("b", "2")
        SoftwareKeyWrapper.keystore.clear()
        val lost = EspStore.forTesting("default", dir, SoftwareKeyWrapper("changes.kek"))
        lost.reset("test")
        assertEquals(3, lost.revision())
        assertFalse(lost.changesSince(2).complete, "a client that saw revision 2 must reload")
        assertTrue(lost.changesSince(3).complete)
        lost.putString("c", "3")
        assertEquals(4, store().revision())
    }

    @Test
    fun `a revision newer than the store means the store was replaced`() {
        val store = store()
        store.putString("a", "1")
        assertFalse(store.changesSince(99).complete)
    }

    @Test
    fun `payloads without history fields still decode`() {
        val contents = Payload.decodeContents("{\"v\":1,\"e\":{}}".toByteArray())
        assertTrue(contents.tombstones.isEmpty())
        assertEquals(0, contents.horizon)
    }
}
